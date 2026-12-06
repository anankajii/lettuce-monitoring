import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';

class PlantClassification {
  const PlantClassification({required this.label, required this.confidence});

  final String label;
  final double confidence;
}

class _Box {
  const _Box(this.x, this.y, this.w, this.h, this.conf, this.cls);

  final double x;
  final double y;
  final double w;
  final double h;
  final double conf;
  final int cls;

  double get area => w * h;
}

/// YOLOv8 detector exported to ONNX (`[1, 6, 8400]` raw anchors).
/// Uses EXIF orientation normalization, NMS, sqrt-area weighted voting,
/// and HSV plant-color verification to maximize accuracy without retraining.
class PlantClassifier {
  // v5 classes: 0=healthy, 1=unhealthy.
  static const _labelMap = {0: 'healthy', 1: 'unhealthy'};
  static const _asset = 'assets/models/lettuce_yolov8_v5.onnx';
  static const _confidenceThreshold = 0.35;
  static const _unknownThreshold = 0.40;
  static const _nmsIouThreshold = 0.45;
  static const _minBoxDim = 24.0; // >= ~3.75% of 640px
  static const _minLeafPixelRatio = 0.06;
  static const _size = 640;

  OrtSession? _session;
  OrtSessionOptions? _options;

  Future<void> load() async {
    if (_session != null) return;
    OrtEnv.instance.init();
    _options = OrtSessionOptions();
    final data = await rootBundle.load(_asset);
    _session = OrtSession.fromBuffer(data.buffer.asUint8List(), _options!);
  }

  Future<PlantClassification> classify(File file) async {
    await load();
    final decodedRaw = img.decodeImage(await file.readAsBytes());
    if (decodedRaw == null) throw const FormatException('Gambar tidak valid');
    // Normalize EXIF orientation from phone cameras before resizing.
    final decoded = img.bakeOrientation(decodedRaw);

    final scale = math.min(_size / decoded.width, _size / decoded.height);
    final resizedWidth = (decoded.width * scale).round();
    final resizedHeight = (decoded.height * scale).round();
    final resized = img.copyResize(
      decoded,
      width: resizedWidth,
      height: resizedHeight,
    );
    final canvas = img.Image(width: _size, height: _size);
    img.fill(canvas, color: img.ColorRgb8(114, 114, 114));
    final left = ((_size - resizedWidth) / 2).round();
    final top = ((_size - resizedHeight) / 2).round();
    img.compositeImage(canvas, resized, dstX: left, dstY: top);
    // ONNX input is NCHW float32, RGB normalized to 0..1.
    final input = Float32List(1 * 3 * _size * _size);
    final plane = _size * _size;
    for (var y = 0; y < _size; y++) {
      for (var x = 0; x < _size; x++) {
        final p = canvas.getPixel(x, y);
        final i = y * _size + x;
        input[i] = p.r / 255.0;
        input[plane + i] = p.g / 255.0;
        input[2 * plane + i] = p.b / 255.0;
      }
    }

    final inputValue = OrtValueTensor.createTensorWithDataList(input, [
      1,
      3,
      _size,
      _size,
    ]);
    final runOptions = OrtRunOptions();
    List<OrtValue?>? outputs;
    try {
      outputs = await _session!.runAsync(runOptions, {
        _session!.inputNames.first: inputValue,
      });
      if (outputs == null || outputs.isEmpty) {
        throw StateError('Output model kosong');
      }
      final output = outputs.first;
      if (output == null) throw StateError('Output model kosong');
      final values = output.value as List;
      final rows = _flatten(values).map((e) => (e as num).toDouble()).toList();

      // YOLOv8 raw output shape: [1, 6, 8400] = x, y, w, h, class0, class1.
      const candidates = 8400;
      final rawBoxes = <_Box>[];
      for (var i = 0; i < candidates; i++) {
        final s0 = rows[4 * candidates + i];
        final s1 = rows[5 * candidates + i];
        final cls = s0 >= s1 ? 0 : 1;
        final conf = s0 >= s1 ? s0 : s1;
        if (conf < _confidenceThreshold) continue;
        final w = rows[2 * candidates + i];
        final h = rows[3 * candidates + i];
        if (w < _minBoxDim || h < _minBoxDim) continue;
        final x = rows[i];
        final y = rows[candidates + i];
        rawBoxes.add(_Box(x, y, w, h, conf, cls));
      }

      final kept = _nms(rawBoxes, _nmsIouThreshold);
      if (kept.isEmpty) {
        return const PlantClassification(
          label: 'Tidak terdeteksi',
          confidence: 0,
        );
      }

      // Weighted voting across all NMS-surviving boxes using conf * sqrt(area).
      var weight0 = 0.0;
      var weight1 = 0.0;
      var maxConf0 = 0.0;
      var maxConf1 = 0.0;
      _Box? topBox0;
      _Box? topBox1;
      for (final b in kept) {
        final weight = b.conf * math.sqrt(b.area);
        if (b.cls == 0) {
          weight0 += weight;
          if (b.conf > maxConf0) {
            maxConf0 = b.conf;
            topBox0 = b;
          }
        } else {
          weight1 += weight;
          if (b.conf > maxConf1) {
            maxConf1 = b.conf;
            topBox1 = b;
          }
        }
      }

      final bestClass = weight0 >= weight1 ? 0 : 1;
      final bestConfidence = bestClass == 0 ? maxConf0 : maxConf1;
      final primaryBox = bestClass == 0 ? topBox0! : topBox1!;

      if (bestConfidence < _unknownThreshold) {
        return PlantClassification(
          label: 'Objek tidak dikenali',
          confidence: bestConfidence,
        );
      }

      if (!_hasLeafColor(canvas, primaryBox)) {
        return PlantClassification(
          label: 'Objek tidak dikenali',
          confidence: bestConfidence,
        );
      }

      return PlantClassification(
        label: _labelMap[bestClass]!,
        confidence: bestConfidence,
      );
    } finally {
      inputValue.release();
      runOptions.release();
      if (outputs != null) {
        for (final o in outputs) {
          o?.release();
        }
      }
    }
  }

  List<_Box> _nms(List<_Box> boxes, double iouThreshold) {
    if (boxes.isEmpty) return const [];
    final sorted = List<_Box>.from(boxes)
      ..sort((a, b) => b.conf.compareTo(a.conf));
    final kept = <_Box>[];
    for (final b in sorted) {
      var drop = false;
      for (final k in kept) {
        if (_iou(b, k) > iouThreshold) {
          drop = true;
          break;
        }
      }
      if (!drop) kept.add(b);
    }
    return kept;
  }

  double _iou(_Box a, _Box b) {
    final ax1 = a.x - a.w / 2;
    final ay1 = a.y - a.h / 2;
    final ax2 = a.x + a.w / 2;
    final ay2 = a.y + a.h / 2;
    final bx1 = b.x - b.w / 2;
    final by1 = b.y - b.h / 2;
    final bx2 = b.x + b.w / 2;
    final by2 = b.y + b.h / 2;

    final ix1 = math.max(ax1, bx1);
    final iy1 = math.max(ay1, by1);
    final ix2 = math.min(ax2, bx2);
    final iy2 = math.min(ay2, by2);
    final iw = math.max(0.0, ix2 - ix1);
    final ih = math.max(0.0, iy2 - iy1);
    final inter = iw * ih;
    if (inter <= 0) return 0.0;
    final union = a.area + b.area - inter;
    return union > 0 ? inter / union : 0.0;
  }

  bool _hasLeafColor(img.Image canvas, _Box box) {
    final x1 = math.max(0, (box.x - box.w / 2).round());
    final y1 = math.max(0, (box.y - box.h / 2).round());
    final x2 = math.min(_size - 1, (box.x + box.w / 2).round());
    final y2 = math.min(_size - 1, (box.y + box.h / 2).round());
    if (x2 <= x1 || y2 <= y1) return false;

    final stepX = math.max(1, (x2 - x1) ~/ 24);
    final stepY = math.max(1, (y2 - y1) ~/ 24);
    var total = 0;
    var plantPixels = 0;

    for (var y = y1; y <= y2; y += stepY) {
      for (var x = x1; x <= x2; x += stepX) {
        total++;
        final p = canvas.getPixel(x, y);
        final r = p.r / 255.0;
        final g = p.g / 255.0;
        final b = p.b / 255.0;
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        final d = maxC - minC;
        if (maxC < 0.08 || d < 0.06) continue;
        final sat = d / maxC;
        if (sat < 0.14) continue;
        double hue;
        if (maxC == r) {
          hue = 60.0 * (((g - b) / d) % 6);
        } else if (maxC == g) {
          hue = 60.0 * (((b - r) / d) + 2);
        } else {
          hue = 60.0 * (((r - g) / d) + 4);
        }
        if (hue < 0) hue += 360.0;
        if (hue >= 24.0 && hue <= 165.0) {
          plantPixels++;
        }
      }
    }
    return total > 0 && (plantPixels / total) >= _minLeafPixelRatio;
  }

  Iterable<dynamic> _flatten(dynamic value) sync* {
    if (value is List) {
      for (final item in value) {
        yield* _flatten(item);
      }
    } else {
      yield value;
    }
  }

  void dispose() {
    _session?.release();
    _session = null;
    _options?.release();
    _options = null;
    OrtEnv.instance.release();
  }
}
