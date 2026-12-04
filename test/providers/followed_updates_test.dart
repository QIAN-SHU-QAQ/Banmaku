import 'package:banmaku/features/home/widgets/followed_updates.dart';
import 'package:banmaku/features/schedule/airing_schedule.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/providers/airing_provider.dart';
import 'package:banmaku/providers/favorite_tracking_provider.dart';
import 'package:banmaku/services/database_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Watching extends FavoriteTrackingNotifier {
  _Watching(String id) {
    state = {id: FavoriteStatus.watching};
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    DatabaseService().resetForTest();
    await DatabaseService().init();
  });

  testWidgets('在看更新只采用确认季度的已播集，未来排期与重名季不混入', (tester) async {
    final db = DatabaseService();
    final work = VideoModel(id: 'bangumi:1', title: '同名第二季');
    await db.addFavorite(work);
    await db.setAiringSubject(100, work);
    await db.setAiringSubject(200, VideoModel(id: 'bangumi:2', title: '同名第一季'));
    final now = DateTime.now();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          favoriteTrackingProvider.overrideWith((ref) => _Watching(work.id)),
          weeklyAiringProvider.overrideWith(
            (ref) async => (
              cachedAt: now,
              episodes: [
                AiringEpisode(
                  airingAt: now.subtract(const Duration(hours: 1)),
                  title: '日文原名',
                  episode: 8,
                  mediaId: 100,
                ),
                AiringEpisode(
                  airingAt: now.add(const Duration(hours: 1)),
                  title: '日文原名',
                  episode: 9,
                  mediaId: 100,
                ),
                AiringEpisode(
                  airingAt: now.subtract(const Duration(hours: 1)),
                  title: '同名',
                  episode: 24,
                  mediaId: 200,
                ),
              ],
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: FollowedUpdates())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('同名第二季 · 已播出第 8 集'), findsOneWidget);
    expect(find.textContaining('第 9 集'), findsNothing);
    expect(find.textContaining('第 24 集'), findsNothing);
    expect(find.textContaining('缓存放送安排'), findsOneWidget);
  });
}
