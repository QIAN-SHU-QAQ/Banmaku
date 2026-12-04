import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_quality_settings.dart';
import '../services/database_service.dart';

class VideoQualityNotifier extends StateNotifier<VideoQualitySettings> {
  VideoQualityNotifier() : super(_read());

  static VideoQualitySettings _read() {
    try {
      return VideoQualitySettings.fromJson(
        jsonDecode(DatabaseService().getVideoQuality()) as Map<String, dynamic>,
      );
    } catch (_) {
      return const VideoQualitySettings();
    }
  }

  Future<void> save(VideoQualitySettings value) async {
    final normalized = VideoQualitySettings.fromJson(value.toJson());
    if (!mounted) return;
    final previous = state;
    state = normalized;
    try {
      await DatabaseService().setVideoQuality(jsonEncode(normalized.toJson()));
    } catch (_) {
      if (mounted && identical(state, normalized)) state = previous;
      rethrow;
    }
  }
}

final videoQualityProvider =
    StateNotifierProvider<VideoQualityNotifier, VideoQualitySettings>(
      (ref) => VideoQualityNotifier(),
    );
