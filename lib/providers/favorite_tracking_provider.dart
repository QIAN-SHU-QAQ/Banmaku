import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum FavoriteStatus {
  planned('想看'),
  watching('在看'),
  completed('已看完'),
  paused('暂搁');

  const FavoriteStatus(this.label);
  final String label;
}

class FavoriteTrackingNotifier
    extends StateNotifier<Map<String, FavoriteStatus>> {
  FavoriteTrackingNotifier() : super(const {}) {
    _ready = _load();
  }

  static const _key = 'favorite_status_v1';
  late final Future<void> _ready;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (!mounted || raw == null) return;
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      final labels = {
        for (final value in FavoriteStatus.values) value.name: value,
      };
      state = {
        for (final entry in values.entries)
          if (labels[entry.value] case final status?) entry.key: status,
      };
    } on FormatException {
      // Older profiles have no status data.
    } on TypeError {
      // Ignore a malformed preference payload.
    }
  }

  Future<void> save(String id, FavoriteStatus? status) async {
    await _ready;
    if (!mounted) return;
    final updated = {...state};
    if (status == null) {
      updated.remove(id);
    } else {
      updated[id] = status;
    }
    state = updated;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(updated.map((key, value) => MapEntry(key, value.name))),
    );
  }
}

final favoriteTrackingProvider = StateNotifierProvider<
  FavoriteTrackingNotifier,
  Map<String, FavoriteStatus>
>((ref) => FavoriteTrackingNotifier());
