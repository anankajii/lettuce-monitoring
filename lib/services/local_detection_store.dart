import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/plant_detection.dart';

class LocalDetectionStore {
  static final LocalDetectionStore _instance = LocalDetectionStore._();
  factory LocalDetectionStore() => _instance;
  LocalDetectionStore._();

  final _changes = StreamController<void>.broadcast();

  Future<Directory> _directory() async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/plant_detections');
    await dir.create(recursive: true);
    return dir;
  }

  Future<PlantDetection> save({
    required File image,
    required String label,
    required double confidence,
    required String source,
  }) async {
    final dir = await _directory();
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final imageFile = File('${dir.path}/$id.jpg');
    await imageFile.writeAsBytes(await image.readAsBytes());
    final detection = PlantDetection(
      label: label,
      confidence: confidence,
      createdAt: DateTime.now(),
      imagePath: imageFile.path,
      source: source,
    );
    final metaFile = File('${dir.path}/$id.json');
    await metaFile.writeAsString(jsonEncode({
      'label': detection.label,
      'confidence': detection.confidence,
      'createdAt': detection.createdAt.toIso8601String(),
      'imagePath': detection.imagePath,
      'source': source,
    }));
    _changes.add(null);
    return detection;
  }

  Stream<List<PlantDetection>> watch() async* {
    yield await load();
    await for (final _ in _changes.stream) {
      yield await load();
    }
  }

  Future<List<PlantDetection>> load() async {
    final dir = await _directory();
    final files = await dir.list().where((e) => e.path.endsWith('.json')).toList();
    final result = <PlantDetection>[];
    for (final entity in files) {
      try {
        final map = jsonDecode(await File(entity.path).readAsString()) as Map<String, dynamic>;
        final path = map['imagePath'] as String?;
        if (path == null || !await File(path).exists()) continue;
        result.add(PlantDetection(
          label: map['label'] as String? ?? 'unknown',
          confidence: (map['confidence'] as num?)?.toDouble() ?? 0,
          createdAt: DateTime.parse(map['createdAt'] as String),
          imagePath: path,
          source: map['source'] as String? ?? 'local',
        ));
      } catch (_) {}
    }
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }
}
