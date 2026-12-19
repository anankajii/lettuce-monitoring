import 'dart:io';

import '../models/plant_detection.dart';
import '../services/cloudflare_service.dart';
import '../services/firebase_service.dart';
import '../services/plant_classifier.dart';
import '../services/local_detection_store.dart';

class PhotoAnalysisService {
  static final PhotoAnalysisService _instance = PhotoAnalysisService._();

  factory PhotoAnalysisService() => _instance;
  PhotoAnalysisService._();

  final _cf = CloudflareService();
  final _fb = FirebaseService();
  final _classifier = PlantClassifier();
  final _local = LocalDetectionStore();

  /// Download foto dari Cloudflare → classify → simpan ke Firebase
  Future<PlantDetection> analyzeFromCloudflare(String photoKey, {String? token}) async {
    // 1. Download foto
    final file = await _cf.downloadPhoto(photoKey, token: token);

    // 2. Validate file size
    final fileSize = await file.length();
    if (fileSize == 0) {
      throw Exception('Downloaded file is empty');
    }

    // 3. Classify
    try {
      final classification = await _classifier.classify(file);

      // 4. Simpan metadata ke Firebase
      // Simpan salinan permanen agar preview dan Riwayat memakai file lokal.
      final detection = await _local.save(
        image: file,
        label: classification.label,
        confidence: classification.confidence,
        source: 'esp32',
      );
      await _saveDetectionToFirebase(detection, photoKey);

      return detection;
    } catch (e) {
      throw Exception('Image classification failed: $e');
    }
  }

  /// Upload + classify foto galeri/kamera + simpan metadata Firebase.
  Future<PlantDetection> analyzeLocalPhoto(
    File file, {
    required String source,
    String? token,
  }) async {
    // Foto HP disimpan lokal. Tidak upload ke Cloudflare dan tidak tulis RTDB.
    final classification = await _classifier.classify(file);
    return _local.save(
      image: file,
      label: classification.label,
      confidence: classification.confidence,
      source: source,
    );
  }

  /// Get latest foto & auto-analyze
  Future<PlantDetection?> analyzeLatestPhoto({String? token}) async {
    try {
      final photos = await _cf.listPhotos(token: token);
      if (photos.isEmpty) return null;

      final latest = photos.reduce(
        (a, b) => a.uploadedAt.isAfter(b.uploadedAt) ? a : b,
      );
      return await analyzeFromCloudflare(latest.key, token: token);
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _saveDetectionToFirebase(
    PlantDetection detection,
    String photoKey,
  ) async {
    await _fb.saveDetection(detection, imageKey: photoKey);
  }
}
