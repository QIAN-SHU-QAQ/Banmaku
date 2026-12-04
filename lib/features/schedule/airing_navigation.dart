import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/video_model.dart';
import '../../providers/airing_provider.dart';
import '../../services/bangumi_api.dart';
import '../../services/database_service.dart';
import 'airing_schedule.dart';

Future<void> openAiringEpisode(
  BuildContext context,
  AiringEpisode episode, {
  bool chooseAgain = false,
}) async {
  final database = DatabaseService();
  final mediaId = episode.mediaId;
  VideoModel? work = mediaId == null ? null : database.airingSubject(mediaId);
  if (mediaId != null && (work == null || chooseAgain)) {
    final results = BangumiApi().searchCatalog(episode.title);
    work = await showDialog<VideoModel>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('确认作品与季度'),
            scrollable: true,
            content: SizedBox(
              width: 480,
              child: FutureBuilder<List<VideoModel>>(
                future: results,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return const Text('作品资料暂不可用，可以继续按片名搜索片源。');
                  }
                  final candidates = snapshot.data ?? const [];
                  if (candidates.isEmpty) return const Text('未找到对应作品，可以继续搜索。');
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '《${episode.title}》第 ${episode.episode} 集，选择对应季度后会记住关联。',
                      ),
                      for (final candidate in candidates)
                        ListTile(
                          title: Text(candidate.title),
                          subtitle: Text(candidate.year ?? '年份未知'),
                          onTap: () => Navigator.pop(dialogContext, candidate),
                        ),
                    ],
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  _search(context, episode);
                },
                child: const Text('按片名搜索'),
              ),
            ],
          ),
    );
    if (!context.mounted || work == null) return;
    await database.setAiringSubject(mediaId, work);
    if (!context.mounted) return;
    ProviderScope.containerOf(
      context,
    ).read(airingBindingsVersionProvider.notifier).state++;
  }
  if (work == null) {
    _search(context, episode);
    return;
  }
  context.push(
    Uri(
      path: '/detail/${work.id}',
      queryParameters: {'catalog': '1', 'episode': episode.episode.toString()},
    ).toString(),
    extra: work,
  );
}

void _search(BuildContext context, AiringEpisode episode) => context.push(
  Uri(
    path: '/search',
    queryParameters: {'q': episode.title, 'from': 'schedule'},
  ).toString(),
);
