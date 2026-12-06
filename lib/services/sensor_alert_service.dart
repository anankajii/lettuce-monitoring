import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/config/sensor_thresholds.dart';
import '../models/sensor_reading.dart';

class SensorAlertService {
  SensorAlertService._();
  static final SensorAlertService _instance = SensorAlertService._();
  factory SensorAlertService() => _instance;

  static const _channel = MethodChannel(
    'com.hidroponik.lettucemonitor/notifications',
  );
  static const _cooldown = Duration(minutes: 10);

  final Map<String, DateTime> _lastNotifiedAt = {};
  final Map<String, String> _lastState = {};
  Future<bool>? _permissionFuture;
  bool _hasPermission = false;
  SensorReading? _pendingReading;

  Future<bool> init() {
    _permissionFuture ??= _requestPermission();
    return _permissionFuture!;
  }

  Future<bool> _requestPermission() async {
    try {
      final granted =
          await _channel.invokeMethod<bool>('requestPermission') ?? false;
      _hasPermission = granted;
      if (!granted) {
        _permissionFuture = null;
      } else if (_pendingReading != null) {
        final reading = _pendingReading!;
        _pendingReading = null;
        unawaited(checkAndNotify(reading));
      }
      return granted;
    } catch (e) {
      _permissionFuture = null;
      debugPrint('Notification permission request failed: $e');
      return false;
    }
  }

  Future<void> checkAndNotify(SensorReading reading) async {
    _pendingReading = reading;
    final granted = _hasPermission ? true : await init();
    if (!granted) return;
    _pendingReading = null;

    final ph = reading.ph;
    if (ph != null) {
      if (ph < SensorThresholds.phMin) {
        await _notify(
          key: 'ph',
          id: 101,
          state: 'low',
          title: 'Peringatan pH Air Rendah',
          body:
              'pH saat ini ${ph.toStringAsFixed(2)} (< ${SensorThresholds.phMin}). Naikkan pH menggunakan larutan pH up.',
        );
      } else if (ph > SensorThresholds.phMax) {
        await _notify(
          key: 'ph',
          id: 101,
          state: 'high',
          title: 'Peringatan pH Air Tinggi',
          body:
              'pH saat ini ${ph.toStringAsFixed(2)} (> ${SensorThresholds.phMax}). Turunkan pH menggunakan larutan pH down.',
        );
      } else {
        _lastState['ph'] = 'normal';
      }
    }

    final tds = reading.tds;
    if (tds != null && SensorThresholds.tdsScaleVerified) {
      if (tds < SensorThresholds.tdsMin) {
        await _notify(
          key: 'tds',
          id: 102,
          state: 'low',
          title: 'Peringatan TDS Rendah',
          body:
              'TDS saat ini ${tds.toStringAsFixed(0)} ppm (< ${SensorThresholds.tdsMin.toStringAsFixed(0)} ppm). Tambahkan larutan nutrisi.',
        );
      } else if (tds > SensorThresholds.tdsMax) {
        await _notify(
          key: 'tds',
          id: 102,
          state: 'high',
          title: 'Peringatan TDS Tinggi',
          body:
              'TDS saat ini ${tds.toStringAsFixed(0)} ppm (> ${SensorThresholds.tdsMax.toStringAsFixed(0)} ppm). Tambahkan air baku.',
        );
      } else {
        _lastState['tds'] = 'normal';
      }
    }

    final temp = reading.waterTemperature;
    if (temp != null) {
      if (temp < SensorThresholds.waterTempMin) {
        await _notify(
          key: 'temp',
          id: 103,
          state: 'low',
          title: 'Peringatan Suhu Air Rendah',
          body:
              'Suhu air ${temp.toStringAsFixed(1)} °C (< ${SensorThresholds.waterTempMin.toStringAsFixed(0)} °C). Periksa pemanas/lingkungan.',
        );
      } else if (temp > SensorThresholds.waterTempMax) {
        await _notify(
          key: 'temp',
          id: 103,
          state: 'high',
          title: 'Peringatan Suhu Air Tinggi',
          body:
              'Suhu air ${temp.toStringAsFixed(1)} °C (> ${SensorThresholds.waterTempMax.toStringAsFixed(0)} °C). Dinginkan tandon air.',
        );
      } else {
        _lastState['temp'] = 'normal';
      }
    }
  }

  Future<void> _notify({
    required String key,
    required int id,
    required String state,
    required String title,
    required String body,
  }) async {
    final now = DateTime.now();
    final prevState = _lastState[key];
    final lastTime = _lastNotifiedAt[key];
    final stateChanged = prevState != state;
    final cooldownPassed =
        lastTime == null || now.difference(lastTime) >= _cooldown;

    if (!stateChanged && !cooldownPassed) return;

    try {
      final sent =
          await _channel.invokeMethod<bool>('showNotification', {
            'id': id,
            'title': title,
            'body': body,
          }) ??
          false;
      if (sent) {
        _lastState[key] = state;
        _lastNotifiedAt[key] = now;
      }
    } catch (e) {
      debugPrint('Show notification failed: $e');
    }
  }
}
