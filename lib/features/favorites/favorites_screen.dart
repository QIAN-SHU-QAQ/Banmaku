import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/play_launcher.dart';
import '../../models/video_model.dart';
import '../../providers/favorite_tracking_provider.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/history_provider.dart';
import '../../services/database_service.dart';
import '../../shared/widgets/desktop_page_header.dart';
import '../../shared/widgets/wide_media_card.dart';
import 'favorite_status_dialog.dart';

enum _FavoriteSort { added, recent, name }

class FavoritesScreen extends ConsumerStatefulWidget {
  const FavoritesScreen({super.key});

  @override
  ConsumerState<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends ConsumerState<FavoritesScreen> {
  FavoriteStatus? _filter;
  _FavoriteSort _sort = _FavoriteSort.added;

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoritesProvider);
    final statuses = ref.watch(favoriteTrackingProvider);
    // 反查观看历史：收藏卡上展示进度并支持一键续播
    ref.watch(historyProvider);
    final visible =
        favorites
            .where((video) => _filter == null || statuses[video.id] == _filter)
            .toList();
    switch (_sort) {
      case _FavoriteSort.added:
        break;
      case _FavoriteSort.recent:
        final db = DatabaseService();
        final watched = {
          for (final video in visible)
            video.id:
                db.historyForVideo(video)?.watchedAt.millisecondsSinceEpoch ??
                0,
        };
        visible.sort(
          (a, b) =>
              watched[b.id]!.compareTo(watched[a.id]!) != 0
                  ? watched[b.id]!.compareTo(watched[a.id]!)
                  : favorites.indexOf(a).compareTo(favorites.indexOf(b)),
        );
      case _FavoriteSort.name:
        visible.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
    }

    return DesktopPage(
      title: '收藏',
      showSearch: true,
      actions: [
        PopupMenuButton<_FavoriteSort>(
          tooltip: '排序',
          initialValue: _sort,
          onSelected: (value) => setState(() => _sort = value),
          itemBuilder:
              (_) => const [
                PopupMenuItem(value: _FavoriteSort.added, child: Text('最近收藏')),
                PopupMenuItem(value: _FavoriteSort.recent, child: Text('最近观看')),
                PopupMenuItem(value: _FavoriteSort.name, child: Text('名称')),
              ],
          icon: const Icon(Icons.sort),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Center(
            child: Text(
              '${favorites.length} 部',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (favorites.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('全部'),
                    selected: _filter == null,
                    onSelected: (_) => setState(() => _filter = null),
                  ),
                  for (final status in FavoriteStatus.values)
                    ChoiceChip(
                      label: Text(status.label),
                      selected: _filter == status,
                      onSelected: (_) => setState(() => _filter = status),
                    ),
                ],
              ),
            ),
          Expanded(
            child:
                favorites.isEmpty
                    ? _buildEmptyState(context)
                    : visible.isEmpty
                    ? const Center(child: Text('这个状态暂无收藏'))
                    : LayoutBuilder(
                      builder: (context, constraints) {
                        final columns =
                            constraints.maxWidth >= 1320
                                ? 3
                                : constraints.maxWidth >= 860
                                ? 2
                                : 1;
                        final scale = MediaQuery.textScalerOf(
                          context,
                        ).scale(14);
                        Widget item(BuildContext context, int index) =>
                            _mediaCard(
                              context,
                              visible[index],
                              statuses[visible[index].id],
                            );
                        final padding = EdgeInsets.all(
                          constraints.maxWidth >= 720 ? 24 : 16,
                        );
                        return columns == 1
                            ? ListView.separated(
                              padding: padding,
                              itemCount: visible.length,
                              itemBuilder: item,
                              separatorBuilder:
                                  (_, _) => const SizedBox(height: 12),
                            )
                            : GridView.builder(
                              padding: padding,
                              itemCount: visible.length,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: 16,
                                    mainAxisSpacing: 16,
                                    mainAxisExtent:
                                        122 +
                                        (scale - 14).clamp(
                                              0.0,
                                              double.infinity,
                                            ) *
                                            5,
                                  ),
                              itemBuilder: item,
                            );
                      },
                    ),
          ),
        ],
      ),
    );
  }

  Widget _mediaCard(
    BuildContext context,
    VideoModel video,
    FavoriteStatus? status,
  ) {
    final history = DatabaseService().historyForVideo(video);
    void openDetails() {
      context.push('/detail/${Uri.encodeComponent(video.id)}', extra: video);
    }

    return WideMediaCard(
      title: video.title,
      coverUrl: video.cover,
      subtitle: status == null ? video.genre : status.label,
      meta:
          history?.episodeTitle ??
          (video.episodes == null ? null : '共 ${video.episodes!.length} 集'),
      progress: history?.progress,
      onTap: openDetails,
      onResume: () {
        if (history != null) {
          resumeFromOriginalSource(context, ref, history);
        } else {
          openDetails();
        }
      },
      onLongPress: () => _editStatus(video, status),
      trailing: IconButton(
        tooltip: '管理收藏',
        icon: const Icon(Icons.more_vert),
        onPressed: () => _editStatus(video, status),
      ),
    );
  }

  Future<void> _editStatus(VideoModel video, FavoriteStatus? status) async {
    final choice = await chooseFavoriteStatus(
      context,
      current: status,
      canRemove: true,
    );
    if (!mounted || choice == null) return;
    if (choice.remove) {
      await ref.read(favoritesProvider.notifier).toggle(video);
      if (!mounted) return;
    }
    await ref
        .read(favoriteTrackingProvider.notifier)
        .save(video.id, choice.status);
  }

  Widget _buildEmptyState(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.favorite_border_rounded,
            size: 28,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 16),
          Text(
            '暂无收藏',
            style: TextStyle(fontSize: 15, color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Text(
            '点击视频详情页的心形按钮添加收藏',
            style: TextStyle(
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}
