import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/video_model.dart';
import '../models/discovery_query.dart';

class LocalCatalog {
  LocalCatalog._(this.snapshotDate, this._works, this._regions);

  static const assetPath = 'assets/catalog/bangumi.json.gz';
  static const pageSize = 24;
  final String snapshotDate;
  final List<_CatalogWork> _works;
  final Map<String, List<_CatalogWork>> _regions;

  static Future<LocalCatalog> load() async {
    final asset = await rootBundle.load(assetPath);
    return compute(
      decode,
      asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
    );
  }

  static LocalCatalog decode(List<int> bytes) {
    final data = jsonDecode(utf8.decode(gzip.decode(bytes))) as Map;
    final works = <_CatalogWork>[];
    final regions = <String, List<_CatalogWork>>{'国产动漫': [], '日本动漫': []};
    for (final row in (data['works'] as List).cast<Map<String, dynamic>>()) {
      final work = _CatalogWork(
        VideoModel.fromJson(row),
        ((row['aliases'] as List?) ?? const []).cast<String>(),
      );
      works.add(work);
      regions[row['region']]?.add(work);
    }
    return LocalCatalog._(data['date'] as String, works, regions);
  }

  List<VideoModel> browse(String category, {int page = 1}) {
    final query = DiscoveryQuery.tryParse(category);
    if (query != null) return browseDiscovery(query, page: page);
    if (category != '全部') {
      return _page(_regions[category] ?? const [], page);
    }
    const regionalSize = pageSize ~/ 2;
    final regions = [
      for (final works in _regions.values)
        _page(works, page, size: regionalSize),
    ];
    return [
      for (var i = 0; i < regionalSize; i++)
        for (final rows in regions)
          if (i < rows.length) rows[i],
    ];
  }

  List<VideoModel> browseDiscovery(DiscoveryQuery query, {int page = 1}) =>
      query
          .select(_works.map((work) => work.video))
          .skip((page - 1) * pageSize)
          .take(pageSize)
          .toList();

  List<VideoModel> search(String keyword, {int page = 1}) {
    final query = _normalize(keyword);
    if (query.isEmpty) return [];
    final matches = List.generate(5, (_) => <_CatalogWork>[]);
    for (final work in _works) {
      final rank = work.matchRank(query);
      if (rank != null) matches[rank].add(work);
    }
    return _page(matches.expand((bucket) => bucket), page);
  }

  static List<VideoModel> _page(
    Iterable<_CatalogWork> works,
    int page, {
    int size = pageSize,
  }) =>
      works
          .skip((page - 1) * size)
          .take(size)
          .map((work) => work.video)
          .toList();
}

class _CatalogWork {
  _CatalogWork(this.video, List<String> aliases)
    : title = _normalize(video.title),
      aliases =
          aliases.map(_normalize).where((name) => name.isNotEmpty).toSet();

  final VideoModel video;
  final String title;
  final Set<String> aliases;

  int? matchRank(String query) {
    if (title == query) return 0;
    if (aliases.contains(query)) return 1;
    if (title.startsWith(query)) return 2;
    if (aliases.any((name) => name.startsWith(query))) return 3;
    if (title.contains(query) || aliases.any((name) => name.contains(query))) {
      return 4;
    }
    return null;
  }
}

final _fullWidthAscii = RegExp(r'[\uFF01-\uFF5E]');
final _separators = RegExp(r'[\p{P}\p{Z}\s]+', unicode: true);

String _normalize(String value) => value
    .replaceAllMapped(
      _fullWidthAscii,
      (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xFEE0),
    )
    .toLowerCase()
    .replaceAll(_separators, '');
