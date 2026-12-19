import 'dart:async';

import 'package:firebase_database/firebase_database.dart';

import '../models/plant_detection.dart';
import '../models/sensor_reading.dart';

class FirebaseService {
  static final FirebaseService _instance = FirebaseService._();
  
  factory FirebaseService() => _instance;
  FirebaseService._();

  final _db = FirebaseDatabase.instance.ref();

  /// Stream data sensor terbaru dari path: devices/esp32_sensor/latest
    Stream<SensorReading?> watchLatestSensor() {
      return _db.child('devices/esp32_sensor/latest').onValue.map((event) {
        final val = event.snapshot.value;
        if (!event.snapshot.exists || val == null || val is! Map) return null;
        return SensorReading.fromMap(
          Map<Object?, Object?>.from(val),
        );
      });
    }

    /// Stream riwayat sensor (limit 100 terbaru, ordered by timestamp)
    Stream<List<SensorReading>> watchSensorHistory() {
      return _db
          .child('sensors/history')
          .orderByChild('timestamp')
          .limitToLast(100)
          .onValue
          .map((event) {
        if (!event.snapshot.exists) return [];
        final map = Map<Object?, Object?>.from(event.snapshot.value as Map);
        return map.entries
            .map((e) => SensorReading.fromMap(
                  Map<Object?, Object?>.from(e.value as Map),
                ))
            .toList()
            .reversed
            .toList();
      });
    }

    /// Stream riwayat deteksi foto (limit 50 terbaru)
    Stream<List<PlantDetection>> watchDetections() {
      return _db
          .child('detections')
          .orderByChild('createdAt')
          .limitToLast(50)
          .onValue
          .map((event) {
        if (!event.snapshot.exists) return [];
        final map = Map<Object?, Object?>.from(event.snapshot.value as Map);
        return map.entries.map((e) {
          final val = Map<String, dynamic>.from(e.value as Map);
          return PlantDetection(
            label: val['label'] ?? 'unknown',
            confidence: (val['confidence'] ?? 0).toDouble(),
            createdAt: DateTime.parse(val['createdAt'] ?? DateTime.now().toIso8601String()),
            imagePath: val['imageKey'] as String?,
            source: val['source'] as String? ?? 'esp32',
          );
        }).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      });
    }

    /// Simpan hasil deteksi ke Firebase RTDB.
    /// Path: detections/{timestamp}_{randomId}
    Future<void> saveDetection(PlantDetection detection, {String? imageKey, String? source}) async {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final id = '$ts-${(ts % 10000)}';
      await _db.child('detections/$id').set({
        'label': detection.label,
        'confidence': detection.confidence,
        'createdAt': detection.createdAt.toIso8601String(),
        'imageKey': imageKey ?? detection.imagePath,
        'source': source ?? 'esp32',
      });
    }

    /// Tulis data sensor terbaru (ESP32 → Cloud Function → DB)
    Future<void> writeSensorReading(SensorReading reading) async {
      await _db.child('sensors/latest').set({
        'ph': reading.ph,
        'tds': reading.tds,
        'waterTemperature': reading.waterTemperature,
        'airTemperature': reading.airTemperature,
        'airHumidity': reading.airHumidity,
        'wifiRssi': reading.wifiRssi,
        'timestamp': reading.timestamp.millisecondsSinceEpoch,
        'source': reading.source,
      });
    }

    /// Status ESP32 online/offline realtime dari path: devices/{deviceId}
    Stream<bool> watchDeviceOnline(String deviceId) {
      late StreamController<bool> controller;
      StreamSubscription<DatabaseEvent>? sub;
      Timer? timer;
      Object? lastVal;
      bool hasData = false;

      bool evaluate(Object? val) {
        if (val is! Map) return false;
        final map = Map<Object?, Object?>.from(val);
        final status = map['status']?.toString().trim().toLowerCase();
        if (status == 'offline' || map['online'] == false) return false;

        final ls = map['lastSeen'];
        if (ls is num && ls > 0) {
          final ms = ls.toInt() < 100000000000 ? ls.toInt() * 1000 : ls.toInt();
          final age = DateTime.now().millisecondsSinceEpoch - ms;
          return age >= 0 && age < 420000; // online jika heartbeat < 7 menit
        }
        return status == 'online' || map['online'] == true;
      }

      void emit() {
        if (!controller.isClosed && hasData) {
          controller.add(evaluate(lastVal));
        }
      }

      controller = StreamController<bool>(
        onListen: () {
          sub = _db.child('devices/$deviceId').onValue.listen(
            (event) {
              hasData = true;
              lastVal = event.snapshot.exists ? event.snapshot.value : null;
              emit();
            },
            onError: controller.addError,
          );
          timer = Timer.periodic(const Duration(seconds: 10), (_) => emit());
        },
        onCancel: () {
          timer?.cancel();
          sub?.cancel();
        },
      );

      return controller.stream.distinct();
    }

    /// Sync data sekaligus dari ESP32 (minta ESP32 kirim data sekarang)
    /// Menggunakan command/syncId untuk menjejak hasil respons.
    /// Jika TimeoutException, berarti ESP32 offline.
    Future<Map?> syncNow() async {
      final id = DateTime.now().millisecondsSinceEpoch.toString();
      await _db.child('devices/esp32_sensor/command/syncId').set(id);

      final data = await _db
          .child('devices/esp32_sensor/latest')
          .onValue
          .map((e) => e.snapshot.value as Map?)
          .firstWhere((v) => v?['syncId'] == id)
          .timeout(const Duration(seconds: 25));
      return data;
    }

    /// Stream lastSeen timestamp dari devices/{deviceId}/lastSeen
    Stream<DateTime?> watchDeviceLastSeen(String deviceId) {
      return _db.child('devices/$deviceId/lastSeen').onValue.map((event) {
        if (!event.snapshot.exists) return null;
        final val = event.snapshot.value;
        if (val is num && val > 0) {
          final ms = val.toInt() < 100000000000 ? val.toInt() * 1000 : val.toInt();
          return DateTime.fromMillisecondsSinceEpoch(ms);
        }
        return null;
      });
    }

    DateTime? _lastHistoryPush;

    /// Catat snapshot sensor ke `sensors/history` maksimal 1x per jam.
    Future<void> recordHistoryIfHourly(SensorReading reading) async {
      final now = DateTime.now();
      if (_lastHistoryPush != null &&
          now.difference(_lastHistoryPush!).inMinutes < 60) {
        return;
      }
      _lastHistoryPush = now;
      try {
        final snap = await _db
            .child('sensors/history')
            .orderByChild('timestamp')
            .limitToLast(1)
            .get();
        if (snap.exists && snap.value is Map) {
          final map = Map<Object?, Object?>.from(snap.value as Map);
          for (final entry in map.values) {
            if (entry is Map) {
              final last = SensorReading.fromMap(Map<Object?, Object?>.from(entry));
              if (now.difference(last.timestamp).inMinutes < 60) {
                _lastHistoryPush = last.timestamp;
                return;
              }
            }
          }
        }
        await _db.child('sensors/history').push().set({
          'ph': reading.ph,
          'tds': reading.tds,
          'waterTemperature': reading.waterTemperature,
          'timestamp': now.millisecondsSinceEpoch,
          'source': reading.source,
        });
      } catch (_) {
        // Abaikan jika gagal tulis riwayat (mis. offline / permission).
      }
    }
}
