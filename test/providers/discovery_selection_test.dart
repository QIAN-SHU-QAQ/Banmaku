import 'package:banmaku/models/discovery_query.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/providers/discovery_selection_provider.dart';
import 'package:banmaku/providers/home_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  test(
    'hero has independent seasonal request and fills only from recent dates',
    () async {
      final keys = <String>[];
      final now = DateTime(2026, 12, 2);
      final seasonal = VideoModel(
        id: 'season',
        title: 'season',
        airDate: DateTime(2026, 10),
        cover: 'https://example.test/season.png',
      );
      final recent = VideoModel(
        id: 'recent',
        title: 'recent',
        airDate: DateTime(2026, 4),
        cover: 'https://example.test/recent.png',
      );
      final old = VideoModel(
        id: 'old',
        title: 'old',
        airDate: DateTime(2011),
        cover: 'https://example.test/old.png',
      );
      final container = ProviderContainer(
        overrides: [
          completedDiscoveryIdsProvider.overrideWithValue({}),
          heroExposureProvider.overrideWith(
            (ref) => HeroExposureNotifier(persist: false),
          ),
          discoveryNowProvider.overrideWithValue(now),
          discoveryPageLoaderProvider.overrideWithValue((
            category, {
            page = 1,
          }) async {
            keys.add(category);
            return DiscoveryQuery.parse(category).section ==
                    DiscoverySection.seasonal
                ? [seasonal]
                : [seasonal, recent, old];
          }),
        ],
      );
      addTearDown(container.dispose);
      expect(
        (await container.read(
          heroCandidatesProvider.future,
        )).map((work) => work.id),
        ['season', 'recent'],
      );
      expect(keys.map((key) => DiscoveryQuery.parse(key).section), [
        DiscoverySection.seasonal,
        DiscoverySection.recent,
      ]);
    },
  );

  test(
    'hero cooldown excludes completed, honors 24 hours and resets backward clock',
    () {
      final now = DateTime(2026, 12, 2, 12);
      final works = [
        for (final id in ['seen', 'fresh', 'completed'])
          VideoModel(id: id, title: id, cover: 'https://example.test/$id.png'),
      ];
      expect(
        selectHeroCandidates(
          works,
          now: now,
          completed: {'completed'},
          exposures: {'seen': now.subtract(const Duration(hours: 23))},
        ).map((work) => work.id),
        ['fresh'],
      );
      expect(
        selectHeroCandidates(
          works,
          now: now,
          completed: {'completed'},
          exposures: {'seen': now.subtract(const Duration(hours: 24))},
        ).map((work) => work.id),
        ['seen', 'fresh'],
      );
      expect(
        selectHeroCandidates(
          works,
          now: now,
          completed: {'completed'},
          exposures: {'seen': now.add(const Duration(hours: 1))},
        ).map((work) => work.id),
        ['seen', 'fresh'],
      );
      final store = HeroExposureNotifier(persist: false);
      addTearDown(store.dispose);
      store.record('seen', now.subtract(const Duration(hours: 25)));
      store.record('seen', now);
      expect(store.state['seen'], now);
    },
  );
  test('full dates and statistics round trip, old records remain unknown', () {
    final legacy = VideoModel.fromJson({
      'id': 'old',
      'title': 'old',
      'year': '2026',
    });
    expect(legacy.airDate, isNull);
    expect(legacy.collectionCount, isNull);
    final work = VideoModel(
      id: 'new',
      title: 'new',
      airDate: DateTime(2026, 10, 2),
      collectionCount: 50,
      ratingCount: 20,
    );
    final restored = VideoModel.fromJson(work.copyWith(title: 'copy').toJson());
    expect(restored.airDate, work.airDate);
    expect(restored.collectionCount, 50);
    expect(restored.ratingCount, 20);
  });

  test('season ranges cross year and leap day with local calendar dates', () {
    expect(seasonBounds(DateTime(2026, 12, 31)), (
      start: DateTime(2026, 10),
      end: DateTime(2027),
    ));
    expect(seasonBounds(DateTime(2024, 2, 29)), (
      start: DateTime(2024),
      end: DateTime(2024, 4),
    ));
  });

  test(
    'seasonal excludes old, future, unknown dates and sorts by collections',
    () {
      final now = DateTime(2026, 12, 2);
      final works = [
        VideoModel(id: 'old', title: 'old', airDate: DateTime(2011)),
        VideoModel(id: '2023', title: '2023', airDate: DateTime(2023)),
        VideoModel(
          id: 'future',
          title: 'future',
          airDate: DateTime(2026, 12, 3),
        ),
        VideoModel(id: 'unknown', title: 'unknown', year: '2026'),
        VideoModel(
          id: 'low',
          title: 'low',
          airDate: DateTime(2026, 10),
          collectionCount: 20,
        ),
        VideoModel(
          id: 'high',
          title: 'high',
          airDate: DateTime(2026, 11),
          collectionCount: 100,
        ),
      ];
      final query = DiscoveryQuery(
        section: DiscoverySection.seasonal,
        now: now,
      );
      expect(query.select(works).map((w) => w.id), ['high', 'low']);
      expect(DiscoveryQuery.parse(query.cacheKey).cacheKey, query.cacheKey);
      expect(
        DiscoveryQuery(
          section: DiscoverySection.recent,
          now: now,
        ).select(works).map((w) => w.id),
        ['high', 'low'],
      );
      expect(
        DiscoveryQuery(
          section: DiscoverySection.classic,
          now: now,
        ).select(works).map((w) => w.id),
        containsAll(['old', '2023']),
      );
    },
  );
}
