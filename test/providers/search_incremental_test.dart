import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:banmaku/features/search/search_screen.dart';
import 'package:banmaku/features/detail/detail_screen.dart';
import 'package:banmaku/providers/bangumi_provider.dart';
import 'package:banmaku/services/bangumi_api.dart';
import 'package:banmaku/shared/widgets/poster_card.dart';
import 'dart:async';
import 'package:banmaku/services/scraper/source_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/providers/search_provider.dart';

void main() {
  const fastSource = SourceConfig(
    id: 'fast',
    name: '快片源',
    baseUrl: 'https://fast.test',
  );
  const slowSource = SourceConfig(
    id: 'slow',
    name: '慢片源',
    baseUrl: 'https://slow.test',
  );

  test(
    'fast source publishes playable results before slow source completes',
    () async {
      final fast = Completer<SearchPage>();
      final slow = Completer<SearchPage>();
      final notifier = SearchNotifier.withPages(
        createPlaybackSearchLoader({
          fastSource: (_, {page = 1}) => fast.future,
          slowSource: (_, {page = 1}) => slow.future,
        }),
      );
      addTearDown(notifier.dispose);
      final pending = notifier.search('新作');
      expect(
        notifier.state.sourceProgress.map((p) => p.status),
        everyElement(SearchSourceStatus.loading),
      );
      fast.complete(SearchPage([VideoModel(id: 'fast:1', title: '新作')]));
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.results.single.id, 'fast:1');
      expect(notifier.state.isLoading, isTrue);
      expect(notifier.state.sourceProgress.map((p) => p.status), [
        SearchSourceStatus.success,
        SearchSourceStatus.loading,
      ]);
      slow.completeError(StateError('offline'));
      await pending;
      expect(notifier.state.results.single.id, 'fast:1');
      expect(notifier.state.failedSources, ['慢片源']);
      expect(notifier.state.error, isNull);
      expect(notifier.state.isLoading, isFalse);
    },
  );

  test(
    'empty and failed sources remain distinct including all failures',
    () async {
      var empty = true;
      final notifier = SearchNotifier.withPages(
        createPlaybackSearchLoader({
          fastSource: (_, {page = 1}) async {
            if (empty) return const SearchPage([]);
            throw StateError('offline');
          },
          slowSource: (_, {page = 1}) async => throw StateError('offline'),
        }),
      );
      addTearDown(notifier.dispose);
      await notifier.search('missing');
      expect(notifier.state.error, isNull);
      expect(notifier.state.sourceProgress.map((p) => p.status), [
        SearchSourceStatus.empty,
        SearchSourceStatus.failure,
      ]);
      empty = false;
      await notifier.search('missing');
      expect(notifier.state.error, contains('所有启用的片源查询失败'));
      expect(
        notifier.state.sourceProgress.map((p) => p.status),
        everyElement(SearchSourceStatus.failure),
      );
    },
  );

  test(
    'clearing and replacing a search ignores late incremental callbacks',
    () async {
      final pending = <String, Completer<SearchPage>>{};
      final notifier = SearchNotifier.withPages(
        createPlaybackSearchLoader({
          fastSource:
              (query, {page = 1}) =>
                  (pending[query] = Completer<SearchPage>()).future,
        }),
      );
      addTearDown(notifier.dispose);
      final old = notifier.search('old');
      notifier.clear();
      final latest = notifier.search('latest');
      pending['latest']!.complete(
        SearchPage([VideoModel(id: 'new', title: 'latest')]),
      );
      await latest;
      pending['old']!.completeError(StateError('late'));
      await old;
      expect(notifier.state.results.single.id, 'new');
      expect(notifier.state.failedSources, isEmpty);
      expect(notifier.state.error, isNull);
    },
  );

  test(
    'incremental pagination merges page snapshots without duplicates',
    () async {
      final slowPage = Completer<SearchPage>();
      final notifier = SearchNotifier.withPages(
        createPlaybackSearchLoader({
          fastSource:
              (_, {page = 1}) async =>
                  SearchPage([VideoModel(id: 'fast:$page', title: 'work')]),
          slowSource:
              (_, {page = 1}) async =>
                  page == 1
                      ? SearchPage([VideoModel(id: 'slow:1', title: 'work')])
                      : slowPage.future,
        }),
      );
      addTearDown(notifier.dispose);
      await notifier.search('work');
      final next = notifier.loadMore();
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.results.map((v) => v.id), [
        'fast:1',
        'slow:1',
        'fast:2',
      ]);
      expect(notifier.state.page, 2);
      slowPage.complete(
        SearchPage([
          VideoModel(id: 'slow:1', title: 'work'),
          VideoModel(id: 'slow:2', title: 'work'),
        ]),
      );
      await next;
      expect(notifier.state.results.map((v) => v.id), [
        'fast:1',
        'slow:1',
        'fast:2',
        'slow:2',
      ]);
      expect(notifier.state.page, 3);
    },
  );

  test('stream wrapper closes for a Future-only loader', () async {
    final results =
        await streamSearchPage(
          (_, {page = 1}) async => const SearchPage([]),
          'work',
        ).toList();
    expect(results, hasLength(1));
  });

  test('cancelled stream suppresses late source completion', () async {
    final slow = Completer<SearchPage>();
    final events = <SearchPage>[];
    final subscription = streamSearchPage(
      createPlaybackSearchLoader({slowSource: (_, {page = 1}) => slow.future}),
      'work',
    ).listen(events.add);
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
    await subscription.cancel();
    slow.completeError(StateError('late'));
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
  });

  test('new search invalidates pending incremental pagination', () async {
    final slow = Completer<SearchPage>();
    final notifier = SearchNotifier.withPages(
      createPlaybackSearchLoader({
        fastSource: (query, {page = 1}) async {
          if (page > 1) return slow.future;
          return SearchPage([VideoModel(id: query, title: query)]);
        },
      }),
    );
    addTearDown(notifier.dispose);
    await notifier.search('old');
    final oldPage = notifier.loadMore();
    await notifier.search('new');
    slow.complete(SearchPage([VideoModel(id: 'old-page', title: 'old')]));
    await oldPage;
    expect(notifier.state.results.single.id, 'new');
    expect(notifier.state.page, 2);
  });

  testWidgets('a timed out source keeps the fast results visible', (
    tester,
  ) async {
    final notifier = SearchNotifier.withPages(
      createPlaybackSearchLoader({
        fastSource:
            (_, {page = 1}) async =>
                SearchPage([VideoModel(id: 'fast', title: 'work')]),
        slowSource: (_, {page = 1}) => Completer<SearchPage>().future,
      }),
    );
    addTearDown(notifier.dispose);
    final search = notifier.search('work');
    await tester.pump();
    expect(notifier.state.results.single.id, 'fast');
    expect(notifier.state.isLoading, isTrue);
    await tester.pump(const Duration(seconds: 10));
    await search;
    expect(notifier.state.results.single.id, 'fast');
    expect(notifier.state.failedSources, ['慢片源']);
    expect(notifier.state.isLoading, isFalse);
  });

  testWidgets(
    'search renders and groups fast results while another source is loading',
    (tester) async {
      final slow = Completer<SearchPage>();
      final fastVersion = VideoModel(
        id: 'fast:1',
        title: '同名作品',
        source: fastSource.name,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSearchPageLoaderProvider.overrideWithValue(
              createPlaybackSearchLoader({
                slowSource: (_, {page = 1}) => slow.future,
                fastSource: (_, {page = 1}) async => SearchPage([fastVersion]),
              }),
            ),
          ],
          child: const MaterialApp(
            home: SearchScreen(initialKeyword: '同名作品', allSources: true),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.widgetWithText(PosterCard, '同名作品'), findsOneWidget);
      expect(find.textContaining('慢片源 · 查询中'), findsOneWidget);
      slow.complete(
        SearchPage([
          VideoModel(id: 'slow:1', title: '同名作品', source: slowSource.name),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(PosterCard, '同名作品'), findsOneWidget);
      expect(find.textContaining('慢片源 · 已返回'), findsOneWidget);
      expect(
        tester
            .widget<PosterCard>(find.widgetWithText(PosterCard, '同名作品'))
            .video
            .id,
        'fast:1',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detail enables fast episodes and preserves selection when slow source returns',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final slow = Completer<SearchPage>();
      VideoModel version(String id, String source) => VideoModel(
        id: id,
        title: '同名作品',
        source: source,
        episodes: [
          EpisodeModel(
            id: 'ep',
            title: '$source 第01集',
            url: 'https://example.test/video.m3u8',
          ),
        ],
      );
      final work = VideoModel(id: 'bangumi:123', title: '同名作品');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bangumiInfoProvider.overrideWith(
              (ref, query) async => const BangumiLookupResult.noMatch(),
            ),
            playbackSearchPageLoaderProvider.overrideWithValue(
              createPlaybackSearchLoader({
                slowSource: (_, {page = 1}) => slow.future,
                fastSource:
                    (_, {page = 1}) async =>
                        SearchPage([version('fast:1', '快片源')]),
              }),
            ),
          ],
          child: MaterialApp(
            home: DetailScreen(id: 'bangumi:123', catalogWork: work),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('快片源 第01集'), findsOneWidget);
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: find.text('立即播放'),
                matching: find.byWidgetPredicate(
                  (widget) => widget is ButtonStyleButton,
                ),
              ),
            )
            .onPressed,
        isNotNull,
      );
      slow.complete(SearchPage([version('slow:1', '慢片源')]));
      await tester.pumpAndSettle();
      expect(find.text('快片源 第01集'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '慢片源'));
      await tester.pumpAndSettle();
      expect(find.text('慢片源 第01集'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'a failed source retries its missing upstream page before advancing',
    () async {
      final slowPages = <int>[];
      final fastPages = <int>[];
      final notifier = SearchNotifier.withPages(
        createPlaybackSearchLoader({
          fastSource: (_, {page = 1}) async {
            fastPages.add(page);
            return SearchPage([VideoModel(id: 'fast:$page', title: 'work')]);
          },
          slowSource: (_, {page = 1}) async {
            slowPages.add(page);
            if (slowPages.length == 1) throw StateError('offline');
            return SearchPage([VideoModel(id: 'slow:$page', title: 'work')]);
          },
        }),
      );
      addTearDown(notifier.dispose);
      await notifier.search('work');
      await notifier.loadMore();
      expect(slowPages, [1, 1]);
      expect(notifier.state.results.map((v) => v.id), contains('slow:1'));
      await notifier.loadMore();
      expect(slowPages, [1, 1, 2]);
      expect(fastPages, [1, 2, 3]);
    },
  );

  testWidgets('valid empty catalog offers an explicit source-search action', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/catalog',
      routes: [
        GoRoute(
          path: '/catalog',
          builder:
              (_, _) => const SearchScreen(
                catalogSearch: true,
                initialKeyword: '缺失新作',
              ),
        ),
        GoRoute(
          path: '/search',
          builder:
              (_, state) => Text('片源关键词 ${state.uri.queryParameters['q']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchProvider.overrideWith(
            (ref, args) => SearchNotifier.withPages(
              (_, {page = 1}) async => const SearchPage([]),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未找到相关动漫'), findsOneWidget);
    await tester.tap(find.text('搜索片源'));
    await tester.pumpAndSettle();
    expect(find.text('片源关键词 缺失新作'), findsOneWidget);
  });

  test('empty local catalog falls through to playable sources', () async {
    var calls = 0;
    final notifier = SearchNotifier.withPages(
      (_, {page = 1}) async => throw StateError('offline'),
      localCatalog:
          (_, {page = 1}) async =>
              const SearchPage([], localCatalogDate: '2026-11-24'),
      playbackFallback: (_, {page = 1}) async {
        calls++;
        return SearchPage([VideoModel(id: 'source:1', title: '新作')]);
      },
    );
    addTearDown(notifier.dispose);
    await notifier.search('新作');
    expect(calls, 1);
    expect(notifier.state.results.single.id, 'source:1');
    expect(notifier.state.usingPlaybackFallback, isTrue);
    expect(notifier.state.localCatalogDate, isNull);
  });

  test('valid empty online catalog does not query local or sources', () async {
    final notifier = SearchNotifier.withPages(
      (_, {page = 1}) async => const SearchPage([]),
      localCatalog: (_, {page = 1}) async => throw StateError('must not run'),
      playbackFallback:
          (_, {page = 1}) async => throw StateError('must not run'),
    );
    addTearDown(notifier.dispose);
    await notifier.search('不存在');
    expect(notifier.state.error, isNull);
    expect(notifier.state.results, isEmpty);
    expect(notifier.state.usingPlaybackFallback, isFalse);
  });
}
