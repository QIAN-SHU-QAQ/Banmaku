import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../providers/airing_provider.dart';
import '../../../providers/favorites_provider.dart';
import '../../../providers/favorite_tracking_provider.dart';
import '../../../providers/history_provider.dart';
import '../../../services/database_service.dart';
import '../../schedule/airing_navigation.dart';
import '../../schedule/airing_schedule.dart';

class FollowedUpdates extends ConsumerWidget {
  const FollowedUpdates({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statuses = ref.watch(favoriteTrackingProvider);
    final watching =
        ref
            .watch(favoritesProvider)
            .where((video) => statuses[video.id] == FavoriteStatus.watching)
            .toList();
    if (watching.isEmpty) return const SizedBox.shrink();
    ref.watch(historyProvider);
    ref.watch(airingBindingsVersionProvider);
    final schedule = ref.watch(weeklyAiringProvider);
    final database = DatabaseService();
    final now = DateTime.now();
    final updates = <String, AiringEpisode>{};
    for (final episode
        in schedule.valueOrNull?.episodes ?? const <AiringEpisode>[]) {
      final work =
          episode.mediaId == null
              ? null
              : database.airingSubject(episode.mediaId!);
      if (work == null || episode.airingAt.isAfter(now)) continue;
      final followed =
          watching
              .where(
                (video) =>
                    video.id == work.id ||
                    'bangumi:${database.getBangumiMapping(video.id)?['subjectId']}' ==
                        work.id,
              )
              .firstOrNull;
      if (followed == null) continue;
      final previous = updates[followed.id];
      if (previous == null || episode.episode > previous.episode) {
        updates[followed.id] = episode;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '在看更新',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: () => context.push('/schedule'),
                child: const Text('新番时间表'),
              ),
              IconButton(
                tooltip: '刷新在看更新',
                onPressed: () => ref.invalidate(weeklyAiringProvider),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (schedule.valueOrNull?.cachedAt case final at?)
            Text('缓存放送安排 · ${at.toLocal()}'),
          if (schedule.isLoading && !schedule.hasValue)
            const Text('正在读取放送安排…')
          else if (schedule.hasError)
            const Text('放送安排暂不可用，收藏和观看记录仍可访问。')
          else if (updates.isEmpty)
            const Text('暂无已关联的放送更新。在时间表中打开对应条目，确认作品与季度后会显示在这里。')
          else
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                ...updates.entries.map((entry) {
                  final video = watching.firstWhere(
                    (video) => video.id == entry.key,
                  );
                  final history = database.historyForVideo(video);
                  final watched = history?.episodeTitle;
                  return ActionChip(
                    avatar: const Icon(Icons.event_available, size: 18),
                    label: Text(
                      '${video.title} · 已播出第 ${entry.value.episode} 集${watched == null ? '' : ' · 看到$watched'}',
                    ),
                    onPressed: () => openAiringEpisode(context, entry.value),
                  );
                }),
              ],
            ),
        ],
      ),
    );
  }
}
