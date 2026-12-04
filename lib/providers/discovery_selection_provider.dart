import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dio/dio.dart';

import '../models/discovery_query.dart';
import '../models/video_model.dart';
import '../features/home/cover_url.dart';
import 'home_provider.dart';
import 'favorites_provider.dart';
import 'favorite_tracking_provider.dart';
import '../services/database_service.dart';

final discoveryNowProvider = Provider<DateTime>((ref) => DateTime.now());
final discoverySectionProvider = StateProvider(
  (ref) => DiscoverySection.seasonal,
);
final discoveryRegionProvider = StateProvider((ref) => DiscoveryRegion.all);
final discoveryQueryProvider = Provider(
  (ref) => DiscoveryQuery(
    section: ref.watch(discoverySectionProvider),
    region: ref.watch(discoveryRegionProvider),
    now: ref.watch(discoveryNowProvider),
  ),
);

/// This pool has its own requests and is not restricted to the current grid page.
final heroCandidatesProvider = FutureProvider.autoDispose<List<VideoModel>>((
  ref,
) async {
  final token = CancelToken();
  var active = true;
  ref.onDispose(() {
    active = false;
    token.cancel();
  });
  final load = ref.watch(discoveryPageLoaderProvider);
  final local = ref.watch(localDiscoveryPageLoaderProvider);
  final now = ref.watch(discoveryNowProvider);
  final region = ref.watch(discoveryRegionProvider);
  final completed = ref.watch(completedDiscoveryIdsProvider);
  Future<List<VideoModel>> candidates(DiscoverySection section) async {
    final query = DiscoveryQuery(section: section, region: region, now: now);
    try {
      final result =
          load is ScopedDiscoveryPageLoader
              ? await load(query.cacheKey, page: 1, cancelToken: token)
              : await load(query.cacheKey, page: 1);
      return query.select(result);
    } catch (_) {
      if (!active) return [];
      return query.select((await local(query.cacheKey, page: 1)).videos);
    }
  }

  final seasonal = await candidates(DiscoverySection.seasonal);
  if (!active) return [];
  final seen = seasonal.map((work) => work.id).toSet();
  final exposures = ref.read(heroExposureProvider);
  final fresh = seasonal.where((work) {
    if (completed.contains(work.id) || discoveryCoverUrl(work.cover) == null) {
      return false;
    }
    final previous = exposures[work.id];
    return previous == null ||
        now.difference(previous).isNegative ||
        now.difference(previous) >= const Duration(hours: 24);
  });
  if (fresh.length >= 4) {
    return seasonal;
  }
  try {
    final recent = await candidates(DiscoverySection.recent);
    return [...seasonal, ...recent.where((work) => seen.add(work.id))];
  } catch (_) {
    return seasonal;
  }
});

final completedDiscoveryIdsProvider = Provider<Set<String>>((ref) {
  final favorites = ref.watch(favoritesProvider);
  final statuses = ref.watch(favoriteTrackingProvider);
  return {
    for (final favorite in favorites)
      if (statuses[favorite.id] == FavoriteStatus.completed) ...[
        favorite.id,
        if (DatabaseService().getBangumiMapping(favorite.id)?['subjectId']
            case final int subjectId)
          'bangumi:$subjectId',
      ],
  };
});

class HeroExposureNotifier extends StateNotifier<Map<String, DateTime>> {
  HeroExposureNotifier({this.persist = true}) : super({}) {
    if (persist) unawaited(_load());
  }
  final bool persist;
  static const preferenceKey = 'discovery_hero_exposures_v1';
  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(preferenceKey);
      if (raw == null || !mounted) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      state = {
        ...{
          for (final entry in decoded.entries)
            if (entry.value is String && DateTime.tryParse(entry.value) != null)
              entry.key: DateTime.parse(entry.value),
        },
        ...state,
      };
    } catch (_) {
      /* A damaged exposure record does not hide the catalog. */
    }
  }

  void record(String id, DateTime now) {
    if (!mounted) return;
    final previous = state[id];
    if (previous != null &&
        !now.difference(previous).isNegative &&
        now.difference(previous) < const Duration(hours: 24)) {
      return;
    }
    state = {
      ...Map.fromEntries(
        state.entries.where(
          (entry) =>
              !now.difference(entry.value).isNegative &&
              now.difference(entry.value) < const Duration(hours: 24),
        ),
      ),
      id: now,
    };
    if (persist) unawaited(_save().catchError((Object _) {}));
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      preferenceKey,
      jsonEncode(state.map((id, time) => MapEntry(id, time.toIso8601String()))),
    );
  }
}

final heroExposureProvider =
    StateNotifierProvider<HeroExposureNotifier, Map<String, DateTime>>(
      (ref) => HeroExposureNotifier(),
    );

List<VideoModel> selectHeroCandidates(
  Iterable<VideoModel> works, {
  required DateTime now,
  Set<String> completed = const {},
  Map<String, DateTime> exposures = const {},
}) {
  final eligible =
      works
          .where(
            (work) =>
                !completed.contains(work.id) &&
                discoveryCoverUrl(work.cover) != null,
          )
          .toList();
  final fresh =
      eligible.where((work) {
        final shown = exposures[work.id];
        return shown == null ||
            now.difference(shown).isNegative ||
            now.difference(shown) >= const Duration(hours: 24);
      }).toList();
  return fresh.isEmpty ? eligible : fresh;
}
