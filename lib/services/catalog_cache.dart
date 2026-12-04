import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/video_model.dart';
import '../models/discovery_query.dart';

class CachedCatalogPage {
  const CachedCatalogPage(
    this.videos,
    this.fetchedAt, {
    this.origin = 'unknown',
    this.snapshotDate,
    this.page = 1,
    this.formatVersion = 3,
  });

  final List<VideoModel> videos;
  final DateTime? fetchedAt;

  /// Dataset provenance, not a claim that an API endpoint was probed.
  final String origin;
  final String? snapshotDate;
  final int page;
  final int formatVersion;
}

/// Stores public catalog pages without replacing a usable page on request failure.
class CatalogCache {
  static Future<void> _writes = Future.value();

  String _scope(String category, {bool legacy = false}) {
    final query = DiscoveryQuery.tryParse(category);
    final scope =
        query == null
            ? category
            : [
              query.section.name,
              query.region.name,
              if (!legacy) query.sort,
              if (query.section == DiscoverySection.seasonal)
                seasonBounds(
                  query.now,
                ).start.toIso8601String().substring(0, 10),
            ].join('|');
    return Uri.encodeComponent(scope);
  }

  String _key(String category, int page) =>
      'catalog_page_v3.${_scope(category)}.$page';

  Future<CachedCatalogPage?> read(String category, {int page = 1}) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    final prefs = await SharedPreferences.getInstance();
    var key = _key(category, page);
    try {
      var raw = prefs.getString(key);
      if (raw == null && page == 1) {
        key = 'catalog_page_v2.${_scope(category, legacy: true)}';
        raw = prefs.getString(key);
      }
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        if (data['version'] != 2 && data['version'] != 3) return null;
        return CachedCatalogPage(
          _videos(data['videos']),
          DateTime.tryParse(data['fetchedAt'] as String? ?? ''),
          origin: data['origin'] as String? ?? 'unknown',
          snapshotDate: data['snapshotDate'] as String?,
          page: data['page'] as int? ?? 1,
          formatVersion: data['version'] as int,
        );
      }
      if (page != 1) return null;
      key = 'discovery_first_page_v1.$category';
      final legacy = prefs.getString(key);
      return legacy == null
          ? null
          : CachedCatalogPage(
            _videos(jsonDecode(legacy)),
            null,
            formatVersion: 1,
          );
    } on FormatException {
      await prefs.remove(key);
      return null;
    } on TypeError {
      await prefs.remove(key);
      return null;
    }
  }

  List<VideoModel> _videos(Object? rows) => [
    for (final row in rows as List)
      VideoModel.fromJson(Map<String, dynamic>.from(row as Map)),
  ];

  Future<void> save(
    String category,
    List<VideoModel> videos,
    DateTime fetchedAt, {
    int page = 1,
    String origin = 'bangumi',
    String? snapshotDate,
  }) {
    if (page < 1) throw ArgumentError.value(page, 'page');
    final encoded = jsonEncode({
      'version': 3,
      'origin': origin,
      'snapshotDate': snapshotDate,
      'page': page,
      'fetchedAt': fetchedAt.toUtc().toIso8601String(),
      'videos': videos.map((video) => video.toJson()).toList(),
    });
    final write = _writes.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_key(category, page), encoded)) {
        throw StateError('保存作品缓存失败');
      }
      // Bound the public page cache; an incomplete group never falls back to
      // archive pagination, so removing an old page cannot mix datasets.
      final keys =
          prefs
              .getKeys()
              .where((key) => key.startsWith('catalog_page_v3.'))
              .toList();
      if (keys.length > 120) {
        DateTime savedAt(String key) {
          try {
            final data = jsonDecode(prefs.getString(key)!);
            return DateTime.tryParse(data['fetchedAt'] as String? ?? '') ??
                DateTime(1970);
          } catch (_) {
            return DateTime(1970);
          }
        }

        keys.sort((a, b) => savedAt(a).compareTo(savedAt(b)));
        for (final key in keys.take(keys.length - 120)) {
          await prefs.remove(key);
        }
      }
    });
    _writes = write.catchError((Object _) {});
    return write;
  }
}
