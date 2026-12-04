import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:banmaku/features/detail/detail_screen.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/models/history_item.dart';
import 'package:banmaku/providers/video_provider.dart';
import 'package:banmaku/providers/bangumi_provider.dart';
import 'package:banmaku/providers/scraper_provider.dart';
import 'package:banmaku/services/bangumi_api.dart';
import 'package:banmaku/services/database_service.dart';
import 'fakes.dart';

void main() {
  testWidgets('详情选中旧源时继续观看仍恢复新源第二集531秒', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = DatabaseService()..resetForTest();
    await db.init();
    addTearDown(db.resetForTest);
    final versions = [
      for (final id in ['modu:1', 'feifan:2'])
        VideoModel(
          id: id,
          title: '测试第一季',
          source: 'Fake',
          episodes: [
            for (var i = 0; i < 2; i++)
              EpisodeModel(
                id: 'ep_$i',
                title: '第${i + 1}集',
                url: 'https://test.local/$id/$i.m3u8',
              ),
          ],
        ),
    ];
    for (var i = 0; i < 2; i++) {
      await db.saveHistory(
        HistoryItem(
          videoId: versions[i].id,
          title: versions[i].title,
          sourceId: 'Fake',
          episodes: versions[i].episodes!,
          episodeIndex: i,
          position: Duration(seconds: i == 0 ? 240 : 531),
          watchedAt: DateTime(2026, 12, 4, i + 1),
        ),
      );
    }
    Map<String, dynamic>? opened;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder:
              (_, __) =>
                  DetailScreen(id: versions.first.id, sourceVersions: versions),
        ),
        GoRoute(
          path: '/player',
          builder: (_, s) {
            opened = s.extra as Map<String, dynamic>;
            return const Scaffold(body: Text('PLAYER'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentScraperProvider.overrideWithValue(FakeScraper()),
          originalSourceDetailProvider.overrideWithValue(
            (id, source) async => versions.firstWhere((v) => v.id == id),
          ),
          videoDetailProvider.overrideWith(
            (ref, id) async => versions.firstWhere((v) => v.id == id),
          ),
          bangumiInfoProvider.overrideWith(
            (ref, q) async => const BangumiLookupResult.noMatch(),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续观看'));
    await tester.pumpAndSettle();
    expect(opened?['videoId'], 'feifan:2');
    expect(opened?['currentIndex'], 1);
    expect(opened?['startAt'], 531);
    await tester.pumpWidget(const SizedBox());
  });
}
