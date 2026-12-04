import 'package:banmaku/core/utils/broadcast_episode.dart';
import 'package:banmaku/features/schedule/airing_navigation.dart';
import 'package:banmaku/features/schedule/airing_schedule.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/services/database_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    DatabaseService().resetForTest();
    await DatabaseService().init();
  });

  test('集号精确匹配，特别篇和重复集号不按列表位置猜测', () {
    EpisodeModel episode(String title) => EpisodeModel(
      id: title,
      title: title,
      url: 'https://example.test/video',
    );
    expect(broadcastEpisodeIndex([episode('SP'), episode('第03集')], 3), 1);
    expect(broadcastEpisodeIndex([episode('第03集'), episode('03')], 3), isNull);
    expect(broadcastEpisodeIndex([episode('第03集 特别篇')], 3), isNull);
    expect(broadcastEpisodeIndex([episode('第01集')], 3), isNull);
  });

  testWidgets('确认过季度的时间表直接打开作品并保留目标集号', (tester) async {
    final database = DatabaseService();
    await database.setAiringSubject(
      123,
      VideoModel(id: 'bangumi:456', title: '第二季'),
    );
    database.resetForTest();
    await database.init();
    expect(database.airingSubject(123)!.id, 'bangumi:456');
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder:
              (context, state) => Scaffold(
                body: TextButton(
                  onPressed:
                      () => openAiringEpisode(
                        context,
                        AiringEpisode(
                          airingAt: DateTime(2026),
                          title: '原名第二季',
                          episode: 8,
                          mediaId: 123,
                        ),
                      ),
                  child: const Text('排期'),
                ),
              ),
        ),
        GoRoute(
          path: '/detail/:id',
          builder:
              (context, state) => Scaffold(
                body: Text(
                  '${state.pathParameters['id']} 第${state.uri.queryParameters['episode']}集 ${(state.extra! as VideoModel).title}',
                ),
              ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.tap(find.text('排期'));
    await tester.pumpAndSettle();
    expect(find.text('bangumi:456 第8集 第二季'), findsOneWidget);
  });
}
