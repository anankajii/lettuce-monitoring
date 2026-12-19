class PlantDetection {
  const PlantDetection({
    required this.label,
    required this.confidence,
    required this.createdAt,
    this.imagePath,
    this.source = 'esp32',
  });

  final String label;
  final double confidence;
  final DateTime createdAt;
  final String? imagePath;
  final String source;
}
