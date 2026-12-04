import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../features/home/home_screen.dart';
import '../../features/search/search_screen.dart';
import '../../features/detail/detail_screen.dart';
import '../../features/player/player_screen.dart';
import '../../features/download/download_screen.dart';
import '../../features/favorites/favorites_screen.dart';
import '../../features/history/history_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/schedule/schedule_screen.dart';
import '../../models/video_model.dart';
import '../../shared/widgets/main_scaffold.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/favorites',
                builder: (context, state) => const FavoritesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/download',
                builder: (context, state) => const DownloadScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/history',
                builder: (context, state) => const HistoryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
      // 全屏搜索页：移出 shell，push 覆盖整个窗口
      GoRoute(
        path: '/schedule',
        builder: (context, state) => const ScheduleScreen(),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) {
          final params = state.uri.queryParameters;
          final keyword = params['q'];
          final from = params['from'];
          final sourceSearch = params['mode'] == 'source';
          final catalog =
              !sourceSearch && (keyword == null || from == 'schedule');
          return SearchScreen(
            initialKeyword: keyword,
            catalogSearch: catalog,
            allSources: !catalog,
            recoverySearch:
                from == 'catalog' || (!sourceSearch && from != 'schedule'),
          );
        },
      ),
      GoRoute(
        path: '/detail/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          final saved = state.extra;
          final isCatalog = state.uri.queryParameters['catalog'] == '1';
          return DetailScreen(
            id: id,
            autoplay: state.uri.queryParameters['play'] == '1',
            chooseEpisode: state.uri.queryParameters['chooseEpisode'] == '1',
            targetEpisode: int.tryParse(
              state.uri.queryParameters['episode'] ?? '',
            ),
            savedVideo: saved is VideoModel ? saved : null,
            catalogWork: isCatalog && saved is VideoModel ? saved : null,
            sourceVersions: saved is List<VideoModel> ? saved : const [],
          );
        },
      ),
      GoRoute(
        path: '/player',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>;
          return PlayerScreen(
            key: ObjectKey(extra),
            videoUrl: extra['videoUrl'] as String,
            title: extra['title'] as String,
            episodes: extra['episodes'] as List<Map<String, String>>?,
            currentIndex: extra['currentIndex'] as int? ?? 0,
            startAt: (extra['startAt'] as num?)?.toInt() ?? 0,
            videoId: extra['videoId'] as String?,
            videoTitle: extra['videoTitle'] as String?,
            cover: extra['cover'] as String?,
            sourceId: extra['sourceId'] as String?,
            sourceName: extra['sourceName'] as String?,
            isLocalFile: extra['isLocalFile'] == true,
          );
        },
      ),
    ],
  );
});
