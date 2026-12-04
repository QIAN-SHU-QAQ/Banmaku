import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:banmaku/core/config/theme.dart';
import 'package:banmaku/features/home/home_screen.dart';
import 'package:banmaku/features/home/widgets/category_tabs.dart';
import 'package:banmaku/features/home/widgets/discovery_hero.dart';
import 'package:banmaku/features/home/widgets/discovery_header.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/models/history_item.dart';
import 'package:banmaku/providers/home_provider.dart';
import 'package:banmaku/providers/history_provider.dart';
import 'package:banmaku/providers/scraper_provider.dart';
import 'package:banmaku/shared/widgets/poster_card.dart';
import 'package:banmaku/services/catalog_cache.dart';
import 'package:banmaku/models/discovery_query.dart';
import 'package:banmaku/providers/discovery_selection_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class LibraryScraper extends FakeScraper {
  final homePages = <int>[];
  bool failHome = false;
  bool empty = false;
  final covers = <int, String>{};
  final descriptions = <int, String>{};
  final titles = <int, String>{};
  Completer<VideoModel>? detailCompleter;

  List<VideoModel> get videos => List.generate(
    24,
    (i) => VideoModel(
      id: 'video-$i',
      title: titles[i] ?? '作品 $i',
      cover: covers[i],
      description: descriptions[i],
      rating: descriptions.containsKey(i) ? 8.8 : null,
      year: '2026',
      genre: '动画',
    ),
  );

  Future<List<VideoModel>> browsePage(String category, {int page = 1}) =>
      (DiscoveryQuery.tryParse(category)?.region.label ?? category) == '全部'
          ? getHome(page: page)
          : getByCategory(category, page: page);

  @override
  Future<List<VideoModel>> getHome({int page = 1}) async {
    homePages.add(page);
    if (failHome) throw StateError('测试数据加载失败');
    return page == 1 && !empty ? videos : [];
  }

  @override
  Future<List<VideoModel>> getByCategory(
    String category, {
    int page = 1,
  }) async => page == 1 ? videos : [];

  /// R4：续播会先刷新详情，这里返回与历史快照对应的新剧集地址。
  @override
  Future<VideoModel> getDetail(String url) async {
    final completer = detailCompleter;
    if (completer != null) return completer.future;
    return VideoModel(
      id: url,
      title: '昨日观看',
      episodes: [
        EpisodeModel(
          id: 'ep',
          title: '第 1 集',
          url: 'https://fake.local/ep',
          playUrl: 'https://fake.local/ep-new',
        ),
      ],
    );
  }
}

class SeededHistory extends HistoryNotifier {
  SeededHistory(List<HistoryItem> items) {
    state = items;
  }
}

class _EmptyCatalogCache extends CatalogCache {
  @override
  Future<CachedCatalogPage?> read(String category, {int page = 1}) async =>
      null;

  @override
  Future<void> save(
    String category,
    List<VideoModel> videos,
    DateTime fetchedAt, {
    int page = 1,
    String origin = 'bangumi',
    String? snapshotDate,
  }) async {}
}

HistoryItem _savedHistory() => HistoryItem(
  videoId: 'saved',
  title: '昨日观看',
  episodeIndex: 0,
  position: const Duration(seconds: 125),
  duration: const Duration(minutes: 24),
  watchedAt: DateTime(2026),
  episodes: [
    EpisodeModel(id: 'ep', title: '第 1 集', url: 'https://fake.local/ep'),
  ],
);

VideoModel _refreshedDetail() => VideoModel(
  id: 'saved',
  title: '昨日观看',
  episodes: [
    EpisodeModel(
      id: 'ep',
      title: '第 1 集',
      url: 'https://fake.local/ep',
      playUrl: 'https://fake.local/ep-new',
    ),
  ],
);

Future<GoRouter> pumpHome(
  WidgetTester tester,
  LibraryScraper scraper,
  Size size, {
  List<HistoryItem> history = const [],
  ThemeData? theme,
  OriginalSourceDetail? originalDetail,
  ValueChanged<Map<String, dynamic>>? onPlayback,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
      GoRoute(
        path: '/search',
        builder: (_, state) {
          final params = state.uri.queryParameters;
          return Scaffold(
            body: Text(
              params.isEmpty
                  ? '搜索页面'
                  : '${params['mode']} / ${params['from']} / ${params['q']}',
            ),
          );
        },
      ),
      GoRoute(
        path: '/schedule',
        builder: (_, __) => const Scaffold(body: Text('时间表页面')),
      ),
      GoRoute(
        path: '/detail/:id',
        builder:
            (_, state) => Scaffold(
              body: Column(
                children: [
                  Text('详情 ${state.pathParameters['id']}'),
                  if (state.uri.queryParameters['catalog'] == '1')
                    const Text('作品详情入口'),
                ],
              ),
            ),
      ),
      GoRoute(
        path: '/player',
        builder: (_, state) {
          final extra = state.extra! as Map<String, dynamic>;
          onPlayback?.call(extra);
          return Scaffold(
            body: Text('续播 ${extra['videoId']} ${extra['startAt']}'),
          );
        },
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentScraperProvider.overrideWithValue(scraper),
        discoveryPageLoaderProvider.overrideWithValue(scraper.browsePage),
        catalogCacheProvider.overrideWithValue(_EmptyCatalogCache()),
        heroCandidatesProvider.overrideWith((ref) async => scraper.videos),
        heroExposureProvider.overrideWith(
          (ref) => HeroExposureNotifier(persist: false),
        ),
        localDiscoveryPageLoaderProvider.overrideWithValue(
          (category, {page = 1}) async => throw StateError('无可用本地索引'),
        ),
        historyProvider.overrideWith((ref) => SeededHistory(history)),
        if (originalDetail != null)
          originalSourceDetailProvider.overrideWithValue(originalDetail),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: theme,
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

HistoryItem _sameEpisodeHistory(String videoId, String source, int seconds) =>
    HistoryItem(
      videoId: videoId,
      title: '同名作品',
      sourceId: source,
      episodeIndex: 0,
      position: Duration(seconds: seconds),
      duration: const Duration(minutes: 24),
      watchedAt: DateTime(2026),
      episodes: [
        EpisodeModel(id: 'ep', title: '第 1 集', url: 'https://fake.local/ep'),
      ],
    );

Future<void> _tabTo(WidgetTester tester, Finder label) async {
  for (var step = 0; step < 8; step++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    if (Focus.of(tester.element(label)).hasPrimaryFocus) return;
  }
  fail('Tab did not focus the card containing $label');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('横幅换批先展示剩余两部，当前批次与发现网格去重', (tester) async {
    const cover = 'https://example.test/six-candidates.png';
    _seedCover(cover);
    final scraper = LibraryScraper();
    for (var i = 0; i < 6; i++) {
      scraper.covers[i] = cover;
    }
    await pumpHome(tester, scraper, const Size(1120, 800));
    expect(find.byTooltip('推荐 1：作品 0'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(PosterCard), matching: find.text('作品 0')),
      findsNothing,
    );
    await tester.tap(find.byTooltip('换一批'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('推荐 1：作品 4'), findsOneWidget);
    expect(find.byTooltip('推荐 2：作品 5'), findsOneWidget);
    expect(find.byTooltip('推荐 3：作品 0'), findsNothing);
    expect(
      find.descendant(of: find.byType(PosterCard), matching: find.text('作品 4')),
      findsNothing,
    );
  });
  for (final size in [
    const Size(616, 600),
    const Size(1120, 720),
    const Size(1728, 1080),
  ]) {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets('横幅长标题和放大字体适应 $size ${theme.brightness}', (tester) async {
        const cover = 'https://example.test/layered-long-title.png';
        _seedCover(cover);
        final scraper =
            LibraryScraper()
              ..covers[0] = cover
              ..titles[0] = '一部拥有很长中文片名的动画作品，用来验证多行标题与操作区之间的空间'
              ..descriptions[0] = List.filled(10, '一段用于检查中文简介换行的内容。').join();
        // Long actual work titles must not force the controls out of the hero.
        await pumpHome(tester, scraper, size, theme: theme, textScale: 1.6);
        expect(find.text('查看详情'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('查看详情'));
        await tester.pumpAndSettle();
        expect(find.text('详情 video-0'), findsOneWidget);
      });
    }
  }

  testWidgets('首页片库导航定位分类，发现导航返回横幅', (tester) async {
    const cover = 'https://example.test/layered-navigation.png';
    _seedCover(cover);
    await pumpHome(
      tester,
      LibraryScraper()..covers[0] = cover,
      const Size(1120, 720),
      history: [_savedHistory()],
    );
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byType(ChoiceChip).first).dy,
      inInclusiveRange(66, 100),
    );
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(DiscoveryHero)).dy, closeTo(66, 1));
    expect(tester.takeException(), isNull);
  });
  testWidgets('The discovery header opens the new anime schedule', (
    tester,
  ) async {
    await pumpHome(tester, LibraryScraper(), const Size(616, 600));

    await tester.tap(find.text('新番时间表'));
    await tester.pumpAndSettle();

    expect(find.text('时间表页面'), findsOneWidget);
  });

  testWidgets('发现页直接进入作品详情', (tester) async {
    await pumpHome(tester, LibraryScraper(), const Size(1280, 800));
    await tester.tap(find.text('作品 0'));
    await tester.pumpAndSettle();
    expect(find.text('详情 video-0'), findsOneWidget);
    expect(find.text('作品详情入口'), findsOneWidget);
  });

  for (final size in [const Size(616, 600), const Size(1728, 1080)]) {
    testWidgets(
      'Recommendation skips broken artwork and opens details at $size',
      (tester) async {
        const broken = 'https://example.test/broken.png';
        const cover = 'https://example.test/recommendation.png';
        const brokenProvider = CachedNetworkImageProvider(broken);
        const provider = CachedNetworkImageProvider(cover);
        final cache = PaintingBinding.instance.imageCache;
        final failure = Completer<ImageInfo>();
        cache.putIfAbsent(
          brokenProvider,
          () => OneFrameImageStreamCompleter(failure.future),
        );
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(16, 24);
        picture.dispose();
        cache.putIfAbsent(
          provider,
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: image)),
          ),
        );
        addTearDown(() {
          cache.evict(brokenProvider);
          cache.evict(provider);
        });

        final scraper =
            LibraryScraper()
              ..covers[1] = broken
              ..covers[2] = cover;
        await pumpHome(tester, scraper, size);
        expect(find.text('片库推荐'), findsOneWidget);

        failure.completeError(StateError('封面读取失败'));
        await tester.pumpAndSettle();

        expect(find.text('片库推荐'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('查看详情'));
        await tester.pumpAndSettle();

        expect(find.text('详情 video-2'), findsOneWidget);
        expect(find.text('作品详情入口'), findsOneWidget);
      },
    );
  }

  testWidgets('推荐列表可以选中作品、换一批并打开当前详情', (tester) async {
    const cover = 'https://example.test/recommendation-list.png';
    const provider = CachedNetworkImageProvider(cover);
    final cache = PaintingBinding.instance.imageCache;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(16, 24);
    picture.dispose();
    cache.putIfAbsent(
      provider,
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
    );
    addTearDown(() => cache.evict(provider));

    final scraper =
        LibraryScraper()
          ..descriptions[2] = List.filled(8, '这是一段用于验证窄窗口布局的长简介。').join();
    for (var index = 0; index < 8; index++) {
      scraper.covers[index] = cover;
    }
    await pumpHome(
      tester,
      scraper,
      const Size(1120, 670),
      theme: AppTheme.dark,
    );
    Finder inRecommendations(String title) => find.descendant(
      of: find.byType(DiscoveryHero),
      matching: find.text(title),
    );

    expect(inRecommendations('作品 0'), findsOneWidget);
    final libraryTop = tester.getTopLeft(find.text('为你发现')).dy;
    await tester.tap(find.byTooltip('推荐 3：作品 2'));
    await tester.pumpAndSettle();
    expect(inRecommendations('作品 2'), findsOneWidget);
    expect(tester.getTopLeft(find.text('为你发现')).dy, libraryTop);
    await tester.tap(find.byTooltip('换一批'));
    await tester.pumpAndSettle();
    expect(inRecommendations('作品 0'), findsNothing);
    expect(inRecommendations('作品 4'), findsOneWidget);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text('详情 video-4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已确认的续播片源显示配置中的当前名称', (tester) async {
    final saved = _sameEpisodeHistory('360zy:28', '旧片源名', 242);
    await pumpHome(
      tester,
      LibraryScraper(),
      const Size(1120, 720),
      history: [saved],
    );
    expect(find.text('360zy'), findsOneWidget);
    expect(find.text('旧片源名'), findsNothing);
  });

  testWidgets(
    'Discovery categories and results are independent of playback source',
    (tester) async {
      final scraper = LibraryScraper();
      await pumpHome(tester, scraper, const Size(1120, 720));
      expect(find.widgetWithText(CategoryTabs, '国产动漫'), findsOneWidget);
      expect(find.widgetWithText(CategoryTabs, '日本动漫'), findsOneWidget);
      expect(find.textContaining('片源：'), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      container.read(sourceVersionProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(scraper.homePages, [1]);
    },
  );

  testWidgets('Empty feed offers retry', (tester) async {
    final scraper = LibraryScraper()..empty = true;
    await pumpHome(tester, scraper, const Size(1120, 720));
    expect(find.text('当季新番暂无条目'), findsOneWidget);
    scraper.empty = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('作品 0'), findsOneWidget);
  });

  testWidgets('Compact continuation preserves the saved episode position', (
    tester,
  ) async {
    await pumpHome(
      tester,
      LibraryScraper(),
      const Size(1120, 720),
      history: [
        HistoryItem(
          videoId: 'saved',
          title: '昨日观看',
          episodeIndex: 0,
          position: const Duration(seconds: 125),
          duration: const Duration(minutes: 24),
          watchedAt: DateTime(2026),
          episodes: [
            EpisodeModel(
              id: 'ep',
              title: '第 1 集',
              url: 'https://fake.local/ep',
            ),
          ],
        ),
      ],
    );
    expect(find.text('继续观看'), findsOneWidget);
    expect(find.text('第 1 集'), findsOneWidget);
    expect(
      tester
          .getSize(
            find
                .ancestor(of: find.text('昨日观看'), matching: find.byType(InkWell))
                .first,
          )
          .height,
      inInclusiveRange(100, 130),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('昨日观看'));
    await tester.pumpAndSettle();
    expect(find.text('续播 saved 125'), findsOneWidget);
  });

  testWidgets('A mouse can drag the compact continuation row', (tester) async {
    await pumpHome(
      tester,
      LibraryScraper(),
      const Size(616, 600),
      history: [
        _savedHistory(),
        _sameEpisodeHistory('28', 'LziApi', 125),
        _sameEpisodeHistory('360zy:28', '360zy', 242),
      ],
    );
    final firstTitle = find.text('昨日观看');
    final before = tester.getTopLeft(firstTitle).dx;

    await tester.drag(
      firstTitle,
      const Offset(-150, 0),
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(firstTitle).dx, lessThan(before));
  });

  testWidgets('R4：切换分支后迟到的成功续播不抢走导航', (tester) async {
    final scraper = LibraryScraper();
    final router = await pumpHome(
      tester,
      scraper,
      const Size(1120, 720),
      history: [_savedHistory()],
    );
    final completer = Completer<VideoModel>();
    scraper.detailCompleter = completer;

    await tester.tap(find.text('昨日观看'));
    await tester.pump();
    router.push('/search');
    await tester.pumpAndSettle();
    expect(find.text('搜索页面'), findsOneWidget);

    completer.complete(_refreshedDetail());
    await tester.pumpAndSettle();

    expect(find.text('搜索页面'), findsOneWidget);
    expect(find.textContaining('续播'), findsNothing);
  });

  testWidgets('R4：切换分支后迟到的失败续播不跳到详情页', (tester) async {
    final scraper = LibraryScraper();
    final router = await pumpHome(
      tester,
      scraper,
      const Size(1120, 720),
      history: [_savedHistory()],
    );
    final completer = Completer<VideoModel>();
    scraper.detailCompleter = completer;

    await tester.tap(find.text('昨日观看'));
    await tester.pump();
    router.push('/search');
    await tester.pumpAndSettle();
    expect(find.text('搜索页面'), findsOneWidget);

    completer.completeError(Exception('network down'));
    await tester.pumpAndSettle();

    expect(find.text('搜索页面'), findsOneWidget);
    expect(find.textContaining('详情 saved'), findsNothing);
  });

  for (final size in [
    const Size(616, 600),
    const Size(800, 600),
    const Size(1120, 720),
    const Size(1280, 800),
    const Size(1728, 1080),
  ]) {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets(
        'Continuation distinguishes sources at $size in ${theme.brightness}',
        (tester) async {
          final history = [
            _sameEpisodeHistory('28', 'LziApi', 125),
            _sameEpisodeHistory('360zy:28', '360zy', 242),
          ];
          final playback = <Map<String, dynamic>>[];
          final requests = <(String, String?)>[];
          final router = await pumpHome(
            tester,
            LibraryScraper(),
            size,
            history: history,
            theme: theme,
            originalDetail: (id, sourceConfigId) async {
              requests.add((id, sourceConfigId));
              final item = history.singleWhere((item) => item.videoId == id);
              return VideoModel(
                id: id,
                title: item.title,
                source: item.sourceId,
                episodes: [
                  EpisodeModel(
                    id: 'ep',
                    title: '第 1 集',
                    url: 'https://$sourceConfigId.test/refreshed.m3u8',
                  ),
                ],
              );
            },
            onPlayback: playback.add,
          );
          for (final (index, timestamp, configId) in [
            (0, '已看 2:05', 'lziapi'),
            (1, '已看 4:02', '360zy'),
          ]) {
            final item = history[index];
            final label = find.text(item.sourceId!);
            expect(label, findsOneWidget);
            final card = find.ancestor(
              of: label,
              matching: find.byType(InkWell),
            );
            final viewport = tester.getRect(
              find.ancestor(of: card, matching: find.byType(ListView)),
            );
            expect(
              find.descendant(of: card, matching: find.text(item.title)),
              findsOneWidget,
            );
            expect(
              find.descendant(of: card, matching: find.text('第 1 集')),
              findsOneWidget,
            );
            expect(
              find.descendant(of: card, matching: find.text(timestamp)),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: card,
                matching: find.byIcon(Icons.movie_outlined),
              ),
              findsOneWidget,
            );
            final progress = tester.widget<LinearProgressIndicator>(
              find.descendant(
                of: card,
                matching: find.byType(LinearProgressIndicator),
              ),
            );
            expect(progress.value, item.progress);

            if (index == 0) {
              expect(
                viewport.intersect(tester.getRect(card)),
                tester.getRect(card),
              );
            }
            await _tabTo(tester, label);
            expect(
              viewport.intersect(tester.getRect(card)),
              tester.getRect(card),
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(requests.last, (item.videoId, configId));
            expect(
              playback.last,
              containsPair('videoUrl', 'https://$configId.test/refreshed.m3u8'),
            );
            expect(playback.last, containsPair('sourceId', item.sourceId));
            expect(
              playback.last,
              containsPair('startAt', item.position.inSeconds),
            );
            expect(playback.last, containsPair('currentIndex', 0));
            router.pop();
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('One discovery grid fits $size and opens a title', (
      tester,
    ) async {
      await pumpHome(tester, LibraryScraper(), size);
      expect(find.text('发现'), findsOneWidget);
      expect(find.text('继续观看'), findsNothing);
      expect(
        tester.getTopLeft(find.byType(ChoiceChip).first).dy -
            tester.getBottomLeft(find.byType(DiscoveryHeader)).dy,
        inInclusiveRange(0, 40),
      );
      expect(
        tester.getTopLeft(find.byType(PosterCard).first).dy -
            tester.getBottomLeft(find.byType(CategoryTabs)).dy,
        inInclusiveRange(0, 24),
      );
      expect(find.text('片库推荐'), findsNothing);
      expect(find.byType(PosterCard), findsWidgets);
      expect(find.text('作品 0'), findsOneWidget);
      expect(find.text('2026 · 动画'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('作品 0'));
      await tester.pumpAndSettle();
      expect(find.text('详情 video-0'), findsOneWidget);
    });
  }

  testWidgets('Category scroll never paginates the hidden home feed', (
    tester,
  ) async {
    final scraper = LibraryScraper();
    await pumpHome(tester, scraper, const Size(1120, 720));
    await tester.tap(find.text('国产动漫'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(scraper.homePages, [1]);
  });

  testWidgets('Refresh action recovers an error and search opens', (
    tester,
  ) async {
    final scraper = LibraryScraper()..failHome = true;
    await pumpHome(tester, scraper, const Size(1120, 720));
    expect(find.text('作品库加载失败'), findsOneWidget);
    scraper.failHome = false;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('作品 0'), findsOneWidget);
    await tester.tap(find.text('搜索作品'));
    await tester.pumpAndSettle();
    expect(find.text('搜索页面'), findsOneWidget);
  });

  testWidgets('Category tabs support keyboard activation', (tester) async {
    String? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CategoryTabs(
            categories: const ['全部', '动画'],
            selectedCategory: '全部',
            onCategorySelected: (value) => selection = value,
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selection, '全部');
  });
}

void _seedCover(String cover) {
  final provider = CachedNetworkImageProvider(cover);
  final cache = PaintingBinding.instance.imageCache;
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(16, 24);
  picture.dispose();
  cache.putIfAbsent(
    provider,
    () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
  );
  addTearDown(() => cache.evict(provider));
}
