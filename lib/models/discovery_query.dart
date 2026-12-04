import 'video_model.dart';

enum DiscoverySection { seasonal, recent, classic }

enum DiscoveryRegion { all, chinese, japanese }

extension DiscoverySectionLabel on DiscoverySection {
  String get label => switch (this) {
    DiscoverySection.seasonal => '当季新番',
    DiscoverySection.recent => '近期作品',
    DiscoverySection.classic => '经典作品',
  };
}

extension DiscoveryRegionLabel on DiscoveryRegion {
  String get label => switch (this) {
    DiscoveryRegion.all => '全部',
    DiscoveryRegion.chinese => '国产动漫',
    DiscoveryRegion.japanese => '日本动漫',
  };
  String? get tag => switch (this) {
    DiscoveryRegion.all => null,
    DiscoveryRegion.chinese => '国产',
    DiscoveryRegion.japanese => '日本',
  };
}

({DateTime start, DateTime end}) seasonBounds(DateTime now) {
  final month = ((now.month - 1) ~/ 3) * 3 + 1;
  return (start: DateTime(now.year, month), end: DateTime(now.year, month + 3));
}

class DiscoveryQuery {
  DiscoveryQuery({
    required this.section,
    this.region = DiscoveryRegion.all,
    DateTime? now,
  }) : now = _dateOnly(now ?? DateTime.now());
  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);
  final DiscoverySection section;
  final DiscoveryRegion region;
  final DateTime now;
  String get day => now.toIso8601String().substring(0, 10);
  String get cacheKey => 'discovery|${section.name}|${region.name}|$day';
  String get sort => section == DiscoverySection.classic ? 'score' : 'heat';
  DateTime get recentStart => DateTime(now.year, now.month, now.day - 364);
  List<String> get airDateFilter => switch (section) {
    DiscoverySection.seasonal => [
      '>=${seasonBounds(now).start.toIso8601String().substring(0, 10)}',
      '<=$day',
    ],
    DiscoverySection.recent => [
      '>=${recentStart.toIso8601String().substring(0, 10)}',
      '<=$day',
    ],
    DiscoverySection.classic => [
      '<${recentStart.toIso8601String().substring(0, 10)}',
    ],
  };
  static DiscoveryQuery parse(String key) {
    final parts = key.split('|');
    return DiscoveryQuery(
      section: DiscoverySection.values.byName(parts[1]),
      region: DiscoveryRegion.values.byName(parts[2]),
      now: DateTime.parse(parts[3]),
    );
  }

  static DiscoveryQuery? tryParse(String key) {
    if (!key.startsWith('discovery|')) return null;
    try {
      return parse(key);
    } catch (_) {
      return null;
    }
  }

  List<VideoModel> select(Iterable<VideoModel> works) {
    final start =
        section == DiscoverySection.seasonal
            ? seasonBounds(now).start
            : recentStart;
    final seen = <String>{};
    final selected =
        works.where((work) {
          if (!seen.add(work.id)) return false;
          if (region != DiscoveryRegion.all && work.region != region.label) {
            return false;
          }
          final date = work.airDate;
          if (section == DiscoverySection.classic) {
            return date == null
                ? (int.tryParse(work.year ?? '') ?? 0) <= now.year
                : date.isBefore(recentStart);
          }
          return date != null && !date.isBefore(start) && !date.isAfter(now);
        }).toList();
    selected.sort((a, b) {
      final primary =
          section == DiscoverySection.classic
              ? (b.rating ?? -1).compareTo(a.rating ?? -1)
              : (b.collectionCount ?? -1).compareTo(a.collectionCount ?? -1);
      if (primary != 0) return primary;
      final secondary = (b.ratingCount ?? -1).compareTo(a.ratingCount ?? -1);
      return secondary != 0 ? secondary : a.id.compareTo(b.id);
    });
    return selected;
  }
}
