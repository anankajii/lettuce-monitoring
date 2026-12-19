import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'dart:io';
import 'package:fl_chart/fl_chart.dart';

import '../models/sensor_reading.dart';
import '../core/config/sensor_thresholds.dart';
import '../core/domain/sensor_evaluator.dart';
import '../services/firebase_service.dart';
import '../services/cloudflare_service.dart';
import '../services/local_detection_store.dart';
import '../models/plant_detection.dart';

/// Layar Riwayat — tab Sensor (timeline) + tab Tanaman (log deteksi).
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen>
    with TickerProviderStateMixin {
  late final TabController _tab = TabController(length: 2, vsync: this);
  late final Stream<bool> _espMesinOnline =
      FirebaseService().watchDeviceOnline('esp32_sensor/status');

  String _selectedDuration = '24 jam';
  DateTime _startDate = DateTime.now().subtract(const Duration(hours: 24));
  DateTime _endDate = DateTime.now();

  final List<String> _durations = ['24 jam', '7 hari', '30 hari'];

  void _selectDuration(String? value) {
    if (value == null) return;
    setState(() {
      _selectedDuration = value;
      switch (value) {
        case '24 jam':
          _startDate = DateTime.now().subtract(const Duration(hours: 24));
          break;
        case '7 hari':
          _startDate = DateTime.now().subtract(const Duration(days: 7));
          break;
        case '30 hari':
          _startDate = DateTime.now().subtract(const Duration(days: 30));
          break;
      }
      _endDate = DateTime.now();
    });
  }

  String _fmtTime(DateTime dt) {
    final t = dt.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
  }

  String _fmtDate(DateTime dt) {
    final d = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF1F5F2),
        elevation: 0,
        title: const Text(
          'Riwayat',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 20),
        ),
      ),
      body: Column(
        children: [
          // ── Filter & Tab Bar ──────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                // Duration selector (dropdown)
                Row(
                  children: [
                    const Text(
                      'Periode: ',
                      style: TextStyle(color: Color(0xFF6B7280), fontSize: 14),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _selectedDuration,
                      underline: const SizedBox(),
                      dropdownColor: Colors.white,
                      items: _durations
                          .map((d) => DropdownMenuItem(value: d, child: Text(d)),)
                          .toList(),
                      onChanged: _selectDuration,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // ESP32 Mesin status indicator — baca dari devices/esp32_01
                StreamBuilder<bool>(
                  stream: _espMesinOnline,
                  builder: (context, snapshot) {
                    final isOnline = snapshot.data ?? false;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isOnline
                            ? Colors.green.withValues(alpha: 0.2)
                            : Colors.red.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isOnline ? Colors.green : Colors.red,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isOnline
                                ? Icons.wifi_rounded
                                : Icons.wifi_off_rounded,
                            size: 12,
                            color: isOnline ? Colors.green : Colors.red,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isOnline
                                ? 'ESP32 Mesin ONLINE'
                                : 'ESP32 Mesin OFFLINE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isOnline ? Colors.green : Colors.red,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                // Tab bar container
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: TabBar(
                    controller: _tab,
                    tabs: const [
                      Tab(text: 'Sensor'),
                      Tab(text: 'Tanaman'),
                    ],
                    labelColor: Colors.white,
                    unselectedLabelColor: const Color(0xFF6B7280),
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                    indicator: BoxDecoration(
                      color: const Color(0xFF16845B),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                  ),
                ),
              ],
            ),
          ),

          // ── Tab Views ─────────────────────────────────────────────────────
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                // Tab Sensor
                _SensorHistoryView(startDate: _startDate, endDate: _endDate),
                // Tab Tanaman
                _PlantHistoryView(startDate: _startDate, endDate: _endDate),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Sensor History View ────────────────────────────────────────────────────────
// Versi dengan grafik interaktif (pH, TDS, Suhu Air)

class _SensorHistoryView extends StatefulWidget {
  const _SensorHistoryView({required this.startDate, required this.endDate});
  final DateTime startDate;
  final DateTime endDate;

  @override
  State<_SensorHistoryView> createState() => _SensorHistoryViewState();
}

class _SensorHistoryViewState extends State<_SensorHistoryView> {
  late final Stream<List<SensorReading>> _historyStream;

  @override
    void initState() {
      super.initState();
      _historyStream = FirebaseService().watchSensorHistory();
    }

  List<FlSpot> _buildSpots(
      List<SensorReading> readings,
      String param,
    ) {
      // Urutkan berdasarkan timestamp terlebih dahulu biar grafik mengalir
      final sorted = List<SensorReading>.from(readings)
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

      final start = widget.startDate;
      final end = widget.endDate;
      final span = math.max(end.difference(start).inHours.toDouble(), 1.0);
      return sorted.map((r) {
        final value = switch (param) {
          'pH' => r.ph,
          'TDS' => r.tds,
          'Suhu Air' => r.waterTemperature,
          _ => 0.0,
        };
        if (value == null) return null;
        final hours = r.timestamp.difference(start).inHours.toDouble();
        return FlSpot(hours, value.toDouble());
      }).whereType<FlSpot>().toList();
    }

  double _calcRange(List<SensorReading> readings, String param) {
    final values = readings.map((r) => switch (param) {
          'pH' => r.ph,
          'TDS' => r.tds,
          'Suhu Air' => r.waterTemperature,
          _ => 0.0,
        }).whereType<double>().toList();
    if (values.isEmpty) return param == 'pH' ? 14 : 100;
    final min = values.reduce((a, b) => a < b ? a : b);
    final max = values.reduce((a, b) => a > b ? a : b);
    // Batasi minimal selisih range agar grafik tidak pecah/flat
    final diff = max - min;
    if (diff < 1.0) {
      return max + 2.0;
    }
    return max + (diff * 0.2);
  }

  double _calcMinRange(List<SensorReading> readings, String param) {
    final values = readings.map((r) => switch (param) {
          'pH' => r.ph,
          'TDS' => r.tds,
          'Suhu Air' => r.waterTemperature,
          _ => 0.0,
        }).whereType<double>().toList();
    if (values.isEmpty) return param == 'pH' ? 0 : 0;
    final min = values.reduce((a, b) => a < b ? a : b);
    final max = values.reduce((a, b) => a > b ? a : b);
    final diff = max - min;
    if (diff < 1.0) {
      return (min - 2.0).clamp(0, double.infinity);
    }
    return (min - (diff * 0.2)).clamp(0, double.infinity);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SensorReading>>(
      stream: _historyStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _EmptyState(
            icon: Icons.error_outline,
            message: 'Gagal mengambil riwayat Firebase',
            shadowColor: Theme.of(context).colorScheme.error,
          );
        }

        final allReadings = snapshot.data ?? [];
        final filtered = allReadings.where((reading) {
          final ts = reading.timestamp;
          return ts.isAfter(widget.startDate) && ts.isBefore(widget.endDate);
        }).toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

        if (filtered.isEmpty) {
          // Show placeholder chart when no data
          final dummy = List.generate(5, (i) => SensorReading(
                timestamp: widget.startDate.add(Duration(hours: i * 4)),
                ph: 5.5 + i * 0.2,
                tds: 300 + i * 50,
                waterTemperature: 22 + i * 1.5,
                airTemperature: 25 + i * 0.5,
                airHumidity: 60 + i * 2,
                wifiRssi: -70,
                source: 'esp32',
              ));
          return _buildPlaceholder(dummy);
        }

        return _buildCharts(filtered);
      },
    );
  }

  Widget _buildPlaceholder(List<SensorReading> dummy) {
    // Show simple chart when no real data; reuse existing chart builder.
    return _buildCharts(dummy);
  }

  Widget _buildCharts(List<SensorReading> readings) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Ringkasan data
          Card(
            elevation: 2,
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _SummaryItem(label: 'Total Data', value: '${readings.length} poin'),
                  _SummaryItem(label: 'Periode', value: '${widget.endDate.difference(widget.startDate).inDays >= 1 ? '${widget.endDate.difference(widget.startDate).inDays} hari' : '${widget.endDate.difference(widget.startDate).inHours} jam'}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Grafik pH
          _ChartSection(
            title: 'pH',
            color: const Color(0xFF7C3AED),
            unit: 'pH',
            spots: _buildSpots(readings, 'pH'),
            rangeMin: _calcMinRange(readings, 'pH'),
            rangeMax: _calcRange(readings, 'pH'),
          ),

          const SizedBox(height: 24),

          // Grafik TDS
          _ChartSection(
            title: 'TDS',
            color: const Color(0xFF0891B2),
            unit: 'ppm',
            spots: _buildSpots(readings, 'TDS'),
            rangeMin: _calcMinRange(readings, 'TDS'),
            rangeMax: _calcRange(readings, 'TDS'),
          ),

          const SizedBox(height: 24),

          // Grafik Suhu Air
          _ChartSection(
            title: 'Suhu Air',
            color: const Color(0xFF2878C8),
            unit: '°C',
            spots: _buildSpots(readings, 'Suhu Air'),
            rangeMin: _calcMinRange(readings, 'Suhu Air'),
            rangeMax: _calcRange(readings, 'Suhu Air'),
          ),

          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({required this.label, required this.value});
  final String label, value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
      ],
    );
  }
}

class _ChartSection extends StatelessWidget {
  const _ChartSection({
    required this.title,
    required this.color,
    required this.unit,
    required this.spots,
    required this.rangeMin,
    required this.rangeMax,
  });

  final String title;
  final Color color;
  final String unit;
  final List<FlSpot> spots;
  final double rangeMin;
  final double rangeMax;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$title ($unit)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 8),
        SizedBox(
          height: 150,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: (spots.isNotEmpty ? spots.last.x : 0) + 1,
              minY: rangeMin,
              maxY: rangeMax,
              lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    curveSmoothness: 0.35,
                    color: color,
                    barWidth: 3,
                    isStrokeCapRound: true,
                    dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(
                      show: true,
                      color: color.withOpacity(0.15),
                    ),
                  ),
              ],
              titlesData: FlTitlesData(
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 30,
                    interval: (rangeMax - rangeMin) / 4,
                    getTitlesWidget: (value, meta) => Text(
                      value.toStringAsFixed(0),
                      style: const TextStyle(fontSize: 10, color: Color(0xFF6B7280)),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: spots.isNotEmpty ? math.max(spots.last.x / 4, 1.0) : 1.0,
                    getTitlesWidget: (value, meta) => Transform.rotate(
                      angle: -math.pi / 4,
                      child: Text(
                        '${value.toInt()}h',
                        style: const TextStyle(fontSize: 8, color: Color(0xFF9CA3AF)),
                      ),
                    ),
                  ),
                ),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              ),
              gridData: FlGridData(show: true, drawVerticalLine: false),
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
      ],
    );
  }
}

class _LogCard extends StatelessWidget {
  const _LogCard({required this.reading});

  final SensorReading reading;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _fmtDate(reading.timestamp),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF111827),
                ),
              ),
              const Spacer(),
              Text(
                _fmtTime(reading.timestamp),
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _SensorMini(
                label: 'pH',
                value: '${reading.ph?.toStringAsFixed(1) ?? '—'}',
                unit: 'pH',
                color: const Color(0xFF7C3AED),
              ),
              _SensorMini(
                label: 'TDS',
                value: '${reading.tds?.toStringAsFixed(0) ?? '—'}',
                unit: 'ppm',
                color: const Color(0xFF0891B2),
              ),
              _SensorMini(
                label: 'Suhu Air',
                value: '${reading.waterTemperature?.toStringAsFixed(1) ?? '—'}',
                unit: '°C',
                color: const Color(0xFF2878C8),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fmtTime(DateTime dt) {
    final t = dt.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
  }

  String _fmtDate(DateTime dt) {
    final d = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }
}

class _SensorMini extends StatelessWidget {
  const _SensorMini({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
  });

  final String label, value, unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.water_drop_rounded, color: color, size: 18),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111827),
            ),
          ),
          Text(
            '$label $unit',
            style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)),
          ),
        ],
      ),
    );
  }
}

// ── Plant History View ────────────────────────────────────────────────────────

class _PlantHistoryView extends StatelessWidget {
  const _PlantHistoryView({required this.startDate, required this.endDate});

  final DateTime startDate, endDate;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<PlantDetection>>(
      stream: LocalDetectionStore().watch(),
      builder: (context, localSnapshot) {
        return StreamBuilder<List<PlantDetection>>(
          stream: FirebaseService().watchDetections(),
          builder: (context, cloudSnapshot) {
            if (localSnapshot.hasError && cloudSnapshot.hasError) {
              return const _EmptyState(
                icon: Icons.error_outline,
                message: 'Gagal memuat riwayat deteksi',
                shadowColor: Colors.red,
              );
            }
            if (!localSnapshot.hasData && !cloudSnapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final localItems = localSnapshot.data ?? const <PlantDetection>[];
            final cloudItems = (cloudSnapshot.data ?? const <PlantDetection>[])
                .where((d) => d.source == 'esp32')
                .where(
                  (cloud) => !localItems.any(
                    (local) =>
                        local.source == 'esp32' &&
                        cloud.createdAt.difference(local.createdAt).abs().inSeconds < 5,
                  ),
                );
            final all = [...localItems, ...cloudItems]
                .where((d) => !d.createdAt.isBefore(startDate))
                .toList()
              ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
            if (all.isEmpty) {
              return const _EmptyState(
                icon: Icons.leak_remove_rounded,
                message: 'Belum ada deteksi tanaman pada rentang ini',
                shadowColor: Colors.green,
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: all.length,
              itemBuilder: (context, i) => _PlantLogCard(detection: all[i]),
            );
          },
        );
      },
    );
  }
}

class _PlantLogCard extends StatelessWidget {
  const _PlantLogCard({required this.detection});

  final PlantDetection detection;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isHealthy = detection.label.toLowerCase() == 'healthy';
    final statusColor = isHealthy
        ? const Color(0xFF16845B)
        : const Color(0xFFDC2626);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _fmtDate(detection.createdAt),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF111827),
                ),
              ),
              const Spacer(),
              Text(
                _fmtTime(detection.createdAt),
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _PlantPhoto(imageKey: detection.imagePath, fallbackColor: statusColor),
          const SizedBox(height: 8),
          Text(
            '${(detection.confidence * 100).toStringAsFixed(1)}% confidence · ${isHealthy ? 'Sehat' : 'Tidak Sehat'}',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: statusColor),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _showDetail(context, detection),
                  icon: const Icon(Icons.info_outline_rounded, size: 16),
                  label: const Text('Detail'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fmtTime(DateTime dt) {
    final t = dt.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
  }

  String _fmtDate(DateTime dt) {
    final d = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  void _showDetail(BuildContext ctx, PlantDetection d) {
    showDialog(
      context: ctx,
      builder: (ctx) => AlertDialog(
        title: const Text('Detail Deteksi'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Status: ${d.label}'),
            const SizedBox(height: 8),
            Text('Confidence: ${(d.confidence * 100).toStringAsFixed(1)}%'),
            const SizedBox(height: 8),
            Text('Waktu: ${_fmtTime(d.createdAt)} ${_fmtDate(d.createdAt)}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }
}

class _PlantPhoto extends StatelessWidget {
  const _PlantPhoto({required this.imageKey, required this.fallbackColor});

  final String? imageKey;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    final key = imageKey;
    if (key == null || key.isEmpty) return _fallback();
    if (key.startsWith('/') || RegExp(r'^[A-Za-z]:[\\\\/]').hasMatch(key)) {
      return _localImage(File(key));
    }
    return FutureBuilder<File>(
      future: CloudflareService().downloadPhoto(key),
      builder: (context, snapshot) {
        if (snapshot.hasData) return _localImage(snapshot.data!);
        if (snapshot.hasError) return _fallback();
        return const SizedBox(
          height: 160,
          child: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }

  Widget _localImage(File file) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.file(
        file,
        height: 160,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallback(),
      ),
    );
  }

  Widget _fallback() {
    return Container(
      height: 160,
      width: double.infinity,
      decoration: BoxDecoration(
        color: fallbackColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(Icons.broken_image_outlined, size: 48, color: fallbackColor),
    );
  }
}

// ── Empty State ────────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.message,
    this.shadowColor,
  });

  final IconData icon;
  final String message;
  final Color? shadowColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final primary = shadowColor ?? cs.primary;

    return Center(
      child: Container(
        margin: const EdgeInsets.all(24),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: primary.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.3),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 48, color: primary),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: Color(0xFF6B7280)),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Helper functions ──────────────────────────────────────────────────────────

String _fmtTime(DateTime dt) {
  final t = dt.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
}

String _fmtDate(DateTime dt) {
  final d = dt.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'Mei',
    'Jun',
    'Jul',
    'Agu',
    'Sep',
    'Okt',
    'Nov',
    'Des',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}
