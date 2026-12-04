import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:banmaku/features/player/player_screen.dart';
import 'package:banmaku/models/history_item.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/providers/search_provider.dart';
import 'package:banmaku/services/database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'playback_session_test.dart' show FakePlatform;

void main() {
  late FakePlatform old;
  late FakePlatform fresh;
  late DatabaseService db;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = DatabaseService()..resetForTest();
    await db.init();
    old = FakePlatform()..fail = true;
    fresh = FakePlatform();
    await db.saveHistory(
      HistoryItem(
        videoId: 'old:1',
        title: '测试 第二季',
        sourceId: 'old',
        episodes: [
          EpisodeModel(
            id: 'ep_1',
            title: '第02集',
            url: 'https://old.test/2.m3u8',
          ),
        ],
        episodeIndex: 0,
        position: const Duration(seconds: 180),
        watchedAt: DateTime.now(),
      ),
    );
  });
  tearDown(() => db.resetForTest());

  VideoModel source({String episode = '02'}) => VideoModel(
    id: 'new:2',
    title: '测试 第二季',
    sourceConfigId: 'new',
    source: '新片源',
    episodes: [
      EpisodeModel(id: 'ep_1', title: episode, url: 'https://new.test/2.m3u8'),
    ],
  );

  Future<void> pumpPlayer(WidgetTester tester, SearchPageLoader load) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var created = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerFactoryProvider.overrideWithValue(
            () => Player(platformPlayer: created++ == 0 ? old : fresh),
          ),
          playerSurfaceProvider.overrideWithValue(
            (_) => const ColoredBox(color: Colors.black),
          ),
          playbackSearchPageLoaderProvider.overrideWithValue(load),
        ],
        child: const MaterialApp(
          home: PlayerScreen(
            videoUrl: 'https://old.test/2.m3u8',
            title: '测试 第二季 - 第02集',
            videoTitle: '测试 第二季',
            videoId: 'old:1',
            sourceId: 'old',
            startAt: 180,
            episodes: [
              {'id': 'ep_1', 'title': '第02集', 'url': 'https://old.test/2.m3u8'},
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('换源续播'), findsOneWidget);
  }

  testWidgets('cancelled source choice preserves the old position and player', (
    tester,
  ) async {
    await pumpPlayer(tester, (_, {page = 1}) async => SearchPage([source()]));
    await tester.tap(find.text('换源续播'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(old.disposed, isFalse);
    expect(fresh.opened, isEmpty);
    expect(db.getHistory().single.position.inSeconds, 180);
  });

  testWidgets(
    'switch source carries position and writes new identity only after seek confirmation',
    (tester) async {
      await db.setBangumiMapping('old:1', {'subjectId': 123, 'season': 2});
      await pumpPlayer(tester, (_, {page = 1}) async => SearchPage([source()]));
      await tester.tap(find.text('换源续播'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新片源'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(
        old.disposed,
        isTrue,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .join(' | '),
      );
      expect(fresh.opened, ['https://new.test/2.m3u8']);
      expect(fresh.starts.single?.inSeconds, 180);
      expect(db.getHistory().map((item) => item.videoId), ['old:1']);
      fresh.emitPosition(Duration.zero);
      fresh.emitPosition(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 6));
      expect(db.getHistory().map((item) => item.videoId), ['old:1']);
      fresh.emitPosition(const Duration(seconds: 181));
      fresh.emitPosition(const Duration(seconds: 182));
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      final updated = db.getHistory().firstWhere(
        (item) => item.videoId == 'new:2',
      );
      expect(updated.sourceId, 'new');
      expect(db.getBangumiMapping('new:2'), {'subjectId': 123, 'season': 2});
      expect(updated.position.inSeconds, 182);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed source lookup leaves the old history unchanged', (
    tester,
  ) async {
    await pumpPlayer(
      tester,
      (_, {page = 1}) async => throw StateError('unavailable'),
    );
    await tester.tap(find.text('换源续播'));
    await tester.pumpAndSettle();
    expect(find.textContaining('换源失败'), findsOneWidget);
    expect(old.disposed, isFalse);
    expect(fresh.opened, isEmpty);
    expect(db.getHistory().single.position.inSeconds, 180);
  });

  testWidgets('shorter replacement media never writes a zero-position record', (
    tester,
  ) async {
    fresh.mediaDuration = const Duration(seconds: 120);
    await pumpPlayer(tester, (_, {page = 1}) async => SearchPage([source()]));
    await tester.tap(find.text('换源续播'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新片源'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('短于续播点'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(db.getHistory().single.videoId, 'old:1');
    expect(db.getHistory().single.position.inSeconds, 180);
  });

  testWidgets(
    'ambiguous episode requires confirmation and cancellation preserves history',
    (tester) async {
      await pumpPlayer(
        tester,
        (_, {page = 1}) async => SearchPage([source(episode: '特别篇')]),
      );
      await tester.tap(find.text('换源续播'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新片源'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('确认对应剧集'), findsOneWidget);
      expect(fresh.opened, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(old.disposed, isFalse);
      expect(db.getHistory().single.position.inSeconds, 180);
    },
  );

  testWidgets(
    'a pending source response cannot replace a user-selected episode',
    (tester) async {
      final pending = Completer<SearchPage>();
      await pumpPlayer(tester, (_, {page = 1}) => pending.future);
      await tester.tap(find.text('换源续播'));
      await tester.pump();
      await tester.tap(find.text('第02集'));
      await tester.pumpAndSettle();
      pending.complete(SearchPage([source()]));
      await tester.pumpAndSettle();
      expect(find.text('选择片源'), findsNothing);
      expect(fresh.opened, isEmpty);
      expect(db.getHistory().single.position.inSeconds, 180);
    },
  );

  testWidgets(
    'GoRouter replacement opens one new player with the new source identity',
    (tester) async {
      var created = 0;
      final router = GoRouter(
        initialLocation: '/player',
        routes: [
          GoRoute(
            path: '/player',
            builder: (_, state) {
              final extra = state.extra as Map<String, dynamic>?;
              if (extra == null) {
                return const PlayerScreen(
                  videoUrl: 'https://old.test/2.m3u8',
                  title: '测试 第二季 - 第02集',
                  videoTitle: '测试 第二季',
                  videoId: 'old:1',
                  startAt: 180,
                  episodes: [
                    {'title': '第02集', 'url': 'https://old.test/2.m3u8'},
                  ],
                );
              }
              return PlayerScreen(
                key: ObjectKey(extra),
                videoUrl: extra['videoUrl'] as String,
                title: extra['title'] as String,
                videoTitle: extra['videoTitle'] as String?,
                videoId: extra['videoId'] as String?,
                sourceId: extra['sourceId'] as String?,
                episodes: extra['episodes'] as List<Map<String, String>>?,
                startAt: extra['startAt'] as int,
                currentIndex: extra['currentIndex'] as int,
              );
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerFactoryProvider.overrideWithValue(
              () => Player(platformPlayer: created++ == 0 ? old : fresh),
            ),
            playerSurfaceProvider.overrideWithValue(
              (_) => const ColoredBox(color: Colors.black),
            ),
            playbackSearchPageLoaderProvider.overrideWithValue(
              (_, {page = 1}) async => SearchPage([source()]),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('换源续播'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新片源'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(
        tester.widget<PlayerScreen>(find.byType(PlayerScreen)).videoId,
        'new:2',
      );
      expect(fresh.starts.single?.inSeconds, 180);
      expect(old.disposed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'duplicate clicks and late search after exit do not open another player',
    (tester) async {
      final pending = Completer<SearchPage>();
      var calls = 0;
      await pumpPlayer(tester, (_, {page = 1}) {
        calls++;
        return pending.future;
      });
      await tester.tap(find.text('换源续播'));
      await tester.pump();
      await tester.tap(find.text('正在查找片源…'));
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox());
      pending.complete(SearchPage([source()]));
      await tester.pump();
      expect(fresh.opened, isEmpty);
      expect(db.getHistory().single.position.inSeconds, 180);
      expect(tester.takeException(), isNull);
    },
  );
}
