import 'dart:async';
import 'package:flutter/material.dart';

import '../data/demo_data.dart';
import '../models/sensor_reading.dart';
import '../services/firebase_service.dart';
import '../services/sensor_alert_service.dart';
import 'analysis_screen.dart';
import 'dashboard_screen.dart';
import 'detection_screen.dart';
import 'detection_history_screen.dart';
import 'history_screen.dart';
import 'monitoring_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;
  final _firebase = FirebaseService();
  final _alerts = SensorAlertService();
  StreamSubscription<SensorReading?>? _sensorSub;
  bool _isSyncing = false;
  DateTime? _lastSynced;

  @override
  void initState() {
    super.initState();
    _alerts.init();
    _sensorSub = _firebase.watchLatestSensor().listen(
      (reading) {
        if (reading != null) {
          _firebase.recordHistoryIfHourly(reading);
          _alerts.checkAndNotify(reading);
        }
      },
      onError: (e) => debugPrint('Firebase sensor alert stream error: $e'),
    );
  }

  @override
  void dispose() {
    _sensorSub?.cancel();
    super.dispose();
  }

  Future<void> _handleSync() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);
    try {
      await _firebase.syncNow();
      if (mounted) {
        setState(() => _lastSynced = DateTime.now());
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Data berhasil disinkronkan')),
        );
      }
    } on TimeoutException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Perangkat tidak merespons (ESP32 mungkin offline)'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal sinkronisasi: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  List<Widget> get _screens => [
      // 0: Beranda
      StreamBuilder<SensorReading?>(
        stream: _firebase.watchLatestSensor(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('Firebase error: ${snapshot.error}');
          }
          final reading = snapshot.data ?? (snapshot.hasData ? null : DemoData.latest);
          return DashboardScreen(
            reading: reading,
            isLoading: _isSyncing,
            lastSynced: _lastSynced ?? reading?.timestamp,
            onSync: _handleSync,
          );
        },
      ),
      // 1: Monitor
      StreamBuilder<SensorReading?>(
        stream: _firebase.watchLatestSensor(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('Firebase monitor error: ${snapshot.error}');
          }
          final reading = snapshot.data ?? (snapshot.hasData ? null : DemoData.latest);
          return MonitoringScreen(
            reading: reading,
            isLoading: _isSyncing,
            lastSynced: _lastSynced ?? reading?.timestamp,
            onRefresh: _handleSync,
          );
        },
      ),
      // 2: Riwayat
      const HistoryScreen(),
      // 3: Analisis
      StreamBuilder<SensorReading?>(
        stream: _firebase.watchLatestSensor(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('Firebase analysis error: ${snapshot.error}');
          }
          final reading = snapshot.data ?? (snapshot.hasData ? null : DemoData.latest);
          return AnalysisScreen(reading: reading);
        },
      ),
      // 4: Deteksi
      StreamBuilder<bool>(
        stream: _firebase.watchDeviceOnline('esp32_cam'),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('Firebase device online error: ${snapshot.error}');
          }
          final online = snapshot.data ?? false;
          return StreamBuilder<DateTime?>(
            stream: _firebase.watchDeviceLastSeen('esp32_cam'),
            builder: (context, snapshot2) {
              final lastSeen = snapshot2.data;
              return DetectionScreen(
                esp32Online: online,
                esp32LastSeen: lastSeen,
                onRequestEsp32Photo: () => debugPrint('Request photo'),
              );
            },
          );
        },
      ),
      // 5: Riwayat foto
      const DetectionHistoryScreen(),
    ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (i) => setState(() => _selectedIndex = i),
        elevation: 8,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.eco_outlined),
            selectedIcon: Icon(Icons.eco_rounded),
            label: 'Beranda',
          ),
          NavigationDestination(
            icon: Icon(Icons.sensors_outlined),
            selectedIcon: Icon(Icons.sensors_rounded),
            label: 'Monitor',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_rounded),
            selectedIcon: Icon(Icons.history_rounded),
            label: 'Riwayat',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights_rounded),
            label: 'Analisis',
          ),
          NavigationDestination(
            icon: Icon(Icons.document_scanner_outlined),
            selectedIcon: Icon(Icons.document_scanner_rounded),
            label: 'Deteksi',
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_library_outlined),
            selectedIcon: Icon(Icons.photo_library_rounded),
            label: 'Foto',
          ),
        ],
      ),
    );
  }
}