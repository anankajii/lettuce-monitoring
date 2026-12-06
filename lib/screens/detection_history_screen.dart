import 'dart:io';

import 'package:flutter/material.dart';

import '../models/plant_detection.dart';
import '../services/cloudflare_service.dart';
import '../services/firebase_service.dart';

class DetectionHistoryScreen extends StatelessWidget {
  const DetectionHistoryScreen({super.key});

  static const _token = 'token-ambil-foto';

  @override
  Widget build(BuildContext context) {
    final firebase = FirebaseService();
    return Scaffold(
      appBar: AppBar(title: const Text('Riwayat Deteksi Foto')),
      body: StreamBuilder<List<PlantDetection>>(
        stream: firebase.watchDetections(),
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Center(child: Text('Gagal memuat riwayat'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final items = snapshot.data!;
          if (items.isEmpty) return const Center(child: Text('Belum ada riwayat foto'));
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, index) => _DetectionTile(detection: items[index]),
          );
        },
      ),
    );
  }
}

class _DetectionTile extends StatelessWidget {
  const _DetectionTile({required this.detection});
  final PlantDetection detection;

  @override
  Widget build(BuildContext context) {
    final key = detection.imagePath;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (key != null && key.isNotEmpty)
            SizedBox(
              height: 210,
              width: double.infinity,
              child: FutureBuilder<File>(
                future: CloudflareService().downloadPhoto(key, token: DetectionHistoryScreen._token),
                builder: (context, snapshot) {
                  if (snapshot.hasError) return const Center(child: Icon(Icons.broken_image_outlined, size: 48));
                  if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
                  return Image.file(snapshot.data!, fit: BoxFit.cover);
                },
              ),
            ),
          ListTile(
            title: Text(detection.label.toUpperCase()),
            subtitle: Text('${detection.createdAt.toLocal()}\nFoto tersimpan di Cloudflare'),
            isThreeLine: true,
            trailing: Text('${(detection.confidence * 100).toStringAsFixed(1)}%'),
          ),
        ],
      ),
    );
  }
}
