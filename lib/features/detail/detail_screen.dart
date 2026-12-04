import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:banmaku/shared/widgets/bangumi_image.dart';

import '../../core/utils/play_launcher.dart';
import '../../core/utils/broadcast_episode.dart';
import '../../models/bangumi_info.dart';
import '../../models/video_model.dart';
import '../../providers/bangumi_provider.dart';
import '../../providers/download_provider.dart';
import '../../providers/favorite_tracking_provider.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/history_provider.dart';
import '../../providers/scraper_provider.dart';
import '../../providers/search_provider.dart';
import '../../providers/video_provider.dart';
import '../../services/bangumi_api.dart';
import '../../services/database_service.dart';
import '../../shared/widgets/desktop_page_header.dart';
import '../../shared/widgets/source_picker.dart';
import '../favorites/favorite_status_dialog.dart';
import '../search/playback_search_groups.dart';
import '../search/widgets/catalog_work_dialog.dart';
import 'widgets/anibt_download_button.dart';
import 'widgets/bangumi_match_dialog.dart';
import 'widgets/subject_summary.dart';

final _catalogPlaybackVersionsProvider = StreamProvider.autoDispose
    .family<SearchPage, VideoModel>((ref, work) async* {
      final search = ref.watch(playbackSearchPageLoaderProvider);
      await for (final result in streamSearchPage(
        search,
        catalogSourceKeyword(work.title),
      )) {
        final matches = <String, VideoModel>{};
        for (final version in result.results) {
          if (version.episodes?.isNotEmpty == true &&
              matchesCatalogPlayback(work, version)) {
            matches.putIfAbsent(version.id, () => version);
          }
        }
        yield SearchPage(
          matches.values.toList(growable: false),
          failedSources: result.failedSources,
          sourceProgress: result.sourceProgress,
        );
      }
    });

class DetailScreen extends ConsumerStatefulWidget {
  final String id;
  final bool autoplay;
  final bool chooseEpisode;
  final int? targetEpisode;
  final VideoModel? savedVideo;
  final VideoModel? catalogWork;
  final List<VideoModel> sourceVersions;

  const DetailScreen({
    super.key,
    required this.id,
    this.autoplay = false,
    this.chooseEpisode = false,
    this.targetEpisode,
    this.savedVideo,
    this.catalogWork,
    this.sourceVersions = const [],
  });

  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen> {
  bool _autoplayTriggered = false;
  String? _selectedSourceVersionId;

  VideoModel? _pickVersion(List<VideoModel> versions) =>
      versions
          .where((item) => item.id == _selectedSourceVersionId)
          .firstOrNull ??
      versions.firstOrNull;

  @override
  Widget build(BuildContext context) {
    return DesktopPage(
      title: '作品详情',
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_rounded),
        tooltip: '返回',
        onPressed: () => context.canPop() ? context.pop() : context.go('/'),
      ),
      child: _buildBody(),
    );
  }

  Widget _buildBody() {
    final saved = widget.savedVideo;
    final catalogWork =
        widget.catalogWork ??
        (saved?.id.startsWith('bangumi:') == true ? saved : null);
    if (catalogWork != null) {
      final versionsProvider = _catalogPlaybackVersionsProvider(catalogWork);
      final versions = ref.watch(versionsProvider);
      final result = versions.valueOrNull;
      final playback = _pickVersion(result?.results ?? const []);
      _selectedSourceVersionId ??= playback?.id;
      _maybeAutoplay(playback);
      return _buildDetail(
        catalogWork,
        playback: playback,
        resumeVersions: result?.results ?? const [],
        sources: _buildSources(
          result?.results ?? const [],
          playback,
          isLoading:
              versions.isLoading ||
              (result?.sourceProgress.any(
                    (source) => source.status == SearchSourceStatus.loading,
                  ) ??
                  false),
          failed: versions.hasError,
          partial: result?.failedSources.isNotEmpty == true,
          sourceProgress: result?.sourceProgress ?? const [],
          onRetry: () => ref.invalidate(versionsProvider),
        ),
      );
    }
    if (widget.sourceVersions.isNotEmpty) {
      final selected = _pickVersion(widget.sourceVersions)!;
      final detailProvider = videoDetailProvider(selected.id);
      final details = ref.watch(detailProvider);
      final playback =
          details.valueOrNull ??
          (selected.episodes?.isNotEmpty == true ? selected : null);
      _maybeAutoplay(playback);
      return _buildDetail(
        widget.sourceVersions.first,
        playback: playback,
        resumeVersions: widget.sourceVersions,
        sources: _buildSources(
          widget.sourceVersions,
          selected,
          isLoading: details.isLoading && playback == null,
          failed: details.hasError && playback == null,
          onRetry: () {
            final scraper = ref.read(currentScraperProvider);
            ref.invalidate(
              sourceVideoDetailProvider((scraper: scraper, id: selected.id)),
            );
            ref.invalidate(detailProvider);
          },
        ),
      );
    }
    final provider =
        saved == null
            ? videoDetailProvider(widget.id)
            : savedVideoDetailProvider(saved);
    final videoDetail = ref.watch(provider);

    return videoDetail.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error:
          (error, stack) => Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 28,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 16),
                Text(
                  '加载失败',
                  style: TextStyle(
                    fontSize: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  error.toString(),
                  style: TextStyle(
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  children: [
                    FilledButton(
                      onPressed: () {
                        if (saved == null) {
                          final scraper = ref.read(currentScraperProvider);
                          ref.invalidate(
                            sourceVideoDetailProvider((
                              scraper: scraper,
                              id: widget.id,
                            )),
                          );
                        }
                        ref.invalidate(provider);
                      },
                      child: const Text('重试'),
                    ),
                    if (saved != null)
                      OutlinedButton(
                        onPressed:
                            () =>
                                pickSourceForSearch(context, ref, saved.title),
                        child: const Text('切换片源'),
                      ),
                  ],
                ),
              ],
            ),
          ),
      data: (video) {
        _maybeAutoplay(video);
        return _buildDetail(video, playback: video);
      },
    );
  }

  void _maybeAutoplay(VideoModel? video) {
    if (!widget.autoplay ||
        widget.chooseEpisode ||
        _autoplayTriggered ||
        video == null ||
        video.episodes?.isNotEmpty != true) {
      return;
    }
    _autoplayTriggered = true;
    final target = widget.targetEpisode;
    final index =
        target == null ? 0 : broadcastEpisodeIndex(video.episodes!, target);
    if (index == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        _playEpisode(video, index);
      }
    });
  }

  Widget _buildSources(
    List<VideoModel> versions,
    VideoModel? selected, {
    required bool isLoading,
    required bool failed,
    bool partial = false,
    List<SearchSourceProgress> sourceProgress = const [],
    required VoidCallback onRetry,
  }) {
    final theme = Theme.of(context);
    final names = [
      for (final version in versions)
        version.source?.trim().isNotEmpty == true ? version.source! : '播放源',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('播放源', style: theme.textTheme.titleSmall),
        if (sourceProgress.isNotEmpty)
          Text(
            sourceProgress
                .map(
                  (source) =>
                      '${source.source.name} · ${switch (source.status) {
                        SearchSourceStatus.loading => '查询中',
                        SearchSourceStatus.success => '已返回',
                        SearchSourceStatus.empty => '无结果',
                        SearchSourceStatus.failure => '失败',
                      }}',
                )
                .join('   '),
            style: theme.textTheme.bodySmall,
          ),
        if (versions.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (var i = 0; i < versions.length; i++)
                ChoiceChip(
                  label: Text(
                    names.indexOf(names[i]) == names.lastIndexOf(names[i])
                        ? names[i]
                        : '${names[i]} · ${i + 1}',
                  ),
                  tooltip: versions[i].title,
                  selected: versions[i].id == selected?.id,
                  onSelected:
                      (_) => setState(
                        () => _selectedSourceVersionId = versions[i].id,
                      ),
                ),
            ],
          ),
        ],
        if (isLoading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(semanticsLabel: '正在查询播放源'),
          )
        else if (failed || partial || versions.isEmpty)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                failed
                    ? '播放源暂不可用'
                    : partial
                    ? '部分播放源查询失败'
                    : '没有找到匹配该作品的播放源',
                style: theme.textTheme.bodySmall,
              ),
              TextButton(onPressed: onRetry, child: const Text('重试播放源')),
            ],
          ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildDetail(
    VideoModel video, {
    required VideoModel? playback,
    Widget? sources,
    List<VideoModel> resumeVersions = const [],
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final query = BangumiQuery(videoId: video.id, title: video.title);
    final bangumiLookup = ref.watch(bangumiInfoProvider(query));
    final bangumi = bangumiLookup.valueOrNull?.info;
    final catalogId =
        video.id.startsWith('bangumi:')
            ? int.tryParse(video.id.substring('bangumi:'.length))
            : bangumi?.subjectId;
    ref.watch(historyProvider);
    ref.watch(favoritesProvider);
    final db = DatabaseService();
    final history =
        widget.chooseEpisode || playback == null
            ? null
            : db.latestHistoryForVersions([playback, ...resumeVersions]);
    final isFavorite = db.favoriteForVideo(video) != null;
    final episodes = playback?.episodes ?? const <EpisodeModel>[];
    // Episode highlighting belongs to the displayed source; Continue watching
    // belongs to the newest confirmed history across this work's versions.
    final watchedIndex =
        playback == null ? null : db.historyForVideo(playback)?.episodeIndex;
    final hasWatchedEpisode =
        watchedIndex != null &&
        watchedIndex >= 0 &&
        watchedIndex < episodes.length;
    final description = video.description?.trim() ?? '';
    final windowWidth = MediaQuery.sizeOf(context).width;
    final wide = windowWidth >= 1200;
    final synopsisInSummary = windowWidth >= 880;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(wide ? 32 : 20, 4, wide ? 32 : 20, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            key: ValueKey(video.id),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SubjectSummary(
                video: video.copyWith(
                  episodes: episodes,
                  cover: video.cover ?? playback?.cover,
                ),
                score: bangumi?.score,
                showSource: sources == null,
                synopsis:
                    description.isEmpty || !synopsisInSummary
                        ? null
                        : _SubjectIntroduction(description: description),
                actions: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (history != null)
                      FilledButton.icon(
                        onPressed:
                            () =>
                                resumeFromOriginalSource(context, ref, history),
                        icon: const Icon(Icons.history_rounded),
                        label: const Text('继续观看'),
                      ),
                    if (!widget.chooseEpisode)
                      FilledButton.icon(
                        style:
                            history == null
                                ? null
                                : FilledButton.styleFrom(
                                  backgroundColor: colors.secondaryContainer,
                                  foregroundColor: colors.onSecondaryContainer,
                                ),
                        onPressed:
                            episodes.isEmpty
                                ? null
                                : () => _playEpisode(playback!, 0),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('立即播放'),
                      ),
                    if (catalogId != null && catalogId > 0)
                      AniBtDownloadButton(
                        subjectId: catalogId,
                        title: video.title,
                      ),
                    OutlinedButton.icon(
                      onPressed: () => _toggleFavorite(video),
                      icon: Icon(
                        isFavorite ? Icons.favorite : Icons.favorite_border,
                        color: isFavorite ? colors.error : null,
                      ),
                      label: Text(isFavorite ? '已收藏' : '收藏'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (sources != null) sources,
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            episodes.isEmpty ? '选集' : '选集 (${episodes.length})',
                            style: theme.textTheme.titleLarge,
                          ),
                          if (widget.targetEpisode case final number?)
                            Text(
                              broadcastEpisodeIndex(episodes, number) == null
                                  ? '第 $number 集 · 当前来源尚未确认对应剧集'
                                  : '第 $number 集 · 点击高亮剧集播放',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.primary,
                              ),
                            )
                          else if (widget.chooseEpisode)
                            Text(
                              '请重新选集',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.primary,
                              ),
                            )
                          else if (hasWatchedEpisode)
                            Text(
                              '看到第 ${watchedIndex + 1} 集',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.primary,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (episodes.isEmpty && sources == null)
                        Text('当前片源暂无剧集', style: theme.textTheme.bodySmall)
                      else if (episodes.isNotEmpty)
                        LayoutBuilder(
                          builder: (context, constraints) {
                            const gap = 8.0;
                            final columns = (constraints.maxWidth / 150)
                                .floor()
                                .clamp(1, 7);
                            final width =
                                (constraints.maxWidth - (columns - 1) * gap) /
                                columns;
                            return Wrap(
                              spacing: gap,
                              runSpacing: gap,
                              children: [
                                for (var i = 0; i < episodes.length; i++)
                                  SizedBox(
                                    width: width,
                                    child: _EpisodeThumbCard(
                                      title: episodes[i].title,
                                      index: i,
                                      isCurrent:
                                          i ==
                                          (widget.targetEpisode == null
                                              ? watchedIndex
                                              : broadcastEpisodeIndex(
                                                episodes,
                                                widget.targetEpisode!,
                                              )),
                                      onTap: () => _playEpisode(playback!, i),
                                      onDownload:
                                          () => _downloadEpisode(playback!, i),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
              if (!synopsisInSummary && description.isNotEmpty) ...[
                const SizedBox(height: 20),
                _SubjectIntroduction(description: description),
              ],
              const SizedBox(height: 20),
              _buildBangumiStatus(video, query, bangumiLookup),
              if (bangumi != null) _buildBangumiDetails(video, bangumi, wide),
            ],
          ),
        ),
      ),
    );
  }

  /// Bangumi 资料状态与手动匹配入口。
  ///
  /// 无论自动匹配为空、资料服务不可用还是角色接口部分降级，这里都能显示
  /// 可操作的提示；宽/窄布局共用，避免窄屏只能在数据栏里找到手选入口。
  Widget _buildBangumiStatus(
    VideoModel video,
    BangumiQuery query,
    AsyncValue<BangumiLookupResult> async,
  ) {
    final lookup = async.valueOrNull;
    final colors = Theme.of(context).colorScheme;

    if (async.isLoading && lookup == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              '正在加载 Bangumi 资料…',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ),
      );
    }

    final unavailable =
        async.hasError ||
        lookup == null ||
        lookup.status == BangumiLookupStatus.unavailable;
    final noMatch = lookup?.status == BangumiLookupStatus.noMatch;
    final partial = lookup?.partial == true;
    final info = lookup?.info;
    // 只有角色资料（没有评分/制作人员）时，宽屏数据栏与窄屏展开区都不会
    // 出现手选入口；这里单独提供，避免用户无法纠正或解除已有映射。
    final incomplete =
        lookup?.status == BangumiLookupStatus.success &&
        !partial &&
        info != null &&
        info.score == null &&
        info.staff.isEmpty;
    if (!unavailable && !noMatch && !partial && !incomplete) {
      return const SizedBox.shrink();
    }

    final title =
        unavailable
            ? 'Bangumi 资料暂不可用'
            : noMatch
            ? '暂无可靠的 Bangumi 匹配'
            : partial
            ? '部分 Bangumi 资料不可用'
            : 'Bangumi 资料不完整';
    final subtitle =
        unavailable
            ? '可重试，或手动选择对应条目'
            : noMatch
            ? '可手动选择对应条目'
            : partial
            ? '评分与制作人员可用，角色资料缺失'
            : '仅有角色资料，可手动选择条目';

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Card(
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
          child: Row(
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (unavailable)
                TextButton(
                  onPressed: () => ref.invalidate(bangumiInfoProvider(query)),
                  child: const Text('重试'),
                ),
              TextButton.icon(
                onPressed: () => _showBangumiMatchDialog(video.id, video.title),
                icon: const Icon(Icons.tune, size: 16),
                label: const Text('手动匹配'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBangumiDetails(
    VideoModel video,
    BangumiInfo bangumi,
    bool wide,
  ) {
    final theme = Theme.of(context);
    final hasProductionInfo = bangumi.score != null || bangumi.staff.isNotEmpty;
    final hasCharacters = bangumi.characters.isNotEmpty;
    final characters = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('角色', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 14,
          children: [
            for (final character in bangumi.characters)
              _CharacterCard(character: character),
          ],
        ),
      ],
    );
    final staff = [
      for (final entry in bangumi.staff)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(entry.role, style: theme.textTheme.bodySmall),
              ),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: Text(entry.name)),
            ],
          ),
        ),
      TextButton.icon(
        onPressed: () => _showBangumiMatchDialog(video.id, video.title),
        icon: const Icon(Icons.tune, size: 16),
        label: const Text('资料不准确？手动匹配'),
      ),
    ];
    final scoreCount = bangumi.scoreCount;
    final ratingSummary =
        scoreCount == null
            ? null
            : Text('$scoreCount 人评分', style: theme.textTheme.bodySmall);
    final credits = Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child:
            wide
                ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('制作资料', style: theme.textTheme.titleMedium),
                      if (ratingSummary != null) ratingSummary,
                      const SizedBox(height: 8),
                      ...staff,
                    ],
                  ),
                )
                : ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text('制作资料', style: theme.textTheme.titleMedium),
                  subtitle: ratingSummary,
                  children: staff,
                ),
      ),
    );
    if (wide && hasCharacters && hasProductionInfo) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: characters),
          const SizedBox(width: 24),
          SizedBox(width: 310, child: credits),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasCharacters) characters,
        if (hasCharacters && hasProductionInfo) const SizedBox(height: 16),
        if (hasProductionInfo) credits,
      ],
    );
  }

  /// R7：手动选择 Bangumi 条目并按完整视频 ID 持久化，避免自动匹配到
  /// 错误作品/季数，也避免同名不同作品共用一份关联。
  Future<void> _showBangumiMatchDialog(String videoId, String title) async {
    final api = ref.read(bangumiApiProvider);
    final existing = DatabaseService().getBangumiMapping(videoId);
    final selected = await showDialog<Object?>(
      context: context,
      builder:
          (_) => BangumiMatchDialog(
            search: (query) => api.searchSubjects(query),
            initialQuery: title,
            title: title,
            hasExistingMapping: existing != null,
            existingLabel: existing?['name']?.toString(),
          ),
    );
    if (selected == null || !mounted) return;
    if (selected is String && selected == BangumiMatchDialog.clearValue) {
      await DatabaseService().removeBangumiMapping(videoId);
    } else if (selected is BangumiSubjectCandidate) {
      await DatabaseService().setBangumiMapping(videoId, {
        'subjectId': selected.subjectId,
        'name': selected.displayTitle,
        'updatedAt': DateTime.now().toIso8601String(),
      });
    }
    ref.invalidate(
      bangumiInfoProvider(BangumiQuery(videoId: videoId, title: title)),
    );
  }

  void _playEpisode(VideoModel video, int index) async {
    final episode = video.episodes![index];

    final url = _directEpisodeUrl(episode);
    if (url != null) {
      _navigateToPlayer(video, index, url);
      return;
    }

    // 否则显示加载中，获取播放地址
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final scraper = ref.read(currentScraperProvider);
      final playUrls = await scraper.getPlayUrls(episode.url);

      if (!mounted) return;
      Navigator.pop(context);

      if (playUrls.isNotEmpty) {
        _navigateToPlayer(video, index, playUrls.first);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('暂无可用播放源')));
        }
      }
    } catch (e) {
      if (mounted) Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('获取播放地址失败: $e')));
      }
    }
  }

  String? _directEpisodeUrl(EpisodeModel episode) =>
      episode.playUrl?.isNotEmpty == true
          ? episode.playUrl
          : episode.urlIsMediaPlayback
          ? episode.url
          : null;

  Future<void> _downloadEpisode(VideoModel video, int index) async {
    final episode = video.episodes![index];
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('正在解析下载地址...')));

    try {
      var url = _directEpisodeUrl(episode);
      if (url == null) {
        final scraper = ref.read(currentScraperProvider);
        final playUrls = await scraper.getPlayUrls(episode.url);
        if (playUrls.isEmpty) {
          if (!mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('暂无可用播放源，无法下载')));
          return;
        }
        url = playUrls.first;
      }
      if (!mounted) return;
      await ref
          .read(downloadTasksProvider.notifier)
          .addTask(
            title: '${video.title} - ${episode.title}',
            url: url,
            videoId: video.id,
            cover: video.cover,
            videoTitle: video.title,
            episodeTitle: episode.title,
            episodeIndex: index,
          );

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已加入下载队列，可在「下载」页查看')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('添加下载失败: $e')));
    }
  }

  Future<void> _toggleFavorite(VideoModel video) async {
    final db = DatabaseService();
    final saved = db.favoriteForVideo(video);
    final selection = await chooseFavoriteStatus(
      context,
      canRemove: saved != null,
      current:
          saved == null ? null : ref.read(favoriteTrackingProvider)[saved.id],
    );
    if (!mounted || selection == null) return;
    if (saved == null || selection.remove) {
      await ref.read(favoritesProvider.notifier).toggle(video);
      if (!mounted) return;
    }
    final id = saved?.id ?? db.favoriteForVideo(video)?.id;
    if (id == null) return;
    await ref
        .read(favoriteTrackingProvider.notifier)
        .save(id, selection.status);
    if (!mounted) return;
    final message =
        selection.remove ? '已取消收藏' : '已标记为${selection.status!.label}';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _navigateToPlayer(VideoModel video, int index, String videoUrl) {
    launchPlayer(
      context,
      videoUrl: videoUrl,
      title: '${video.title} - ${video.episodes![index].title}',
      episodes:
          video.episodes!
              .map(
                (e) => {
                  'id': e.id,
                  'title': e.title,
                  'url': e.playUrl ?? e.url,
                  'pageUrl': e.url,
                  'media': e.urlIsMediaPlayback ? 'true' : 'false',
                },
              )
              .toList(),
      currentIndex: index,
      videoId: DatabaseService().historyIdForVideo(video),
      videoTitle: video.title,
      cover: video.cover,
      sourceId: video.sourceConfigId ?? video.source,
      sourceName: video.source,
    );
  }
}

class _SubjectIntroduction extends StatefulWidget {
  const _SubjectIntroduction({required this.description});

  final String description;

  @override
  State<_SubjectIntroduction> createState() => _SubjectIntroductionState();
}

class _SubjectIntroductionState extends State<_SubjectIntroduction> {
  static const _previewLines = 3;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.6,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final preview = TextPainter(
          text: TextSpan(text: widget.description, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: _previewLines,
          ellipsis: '…',
        )..layout(maxWidth: constraints.maxWidth);
        final canExpand = preview.didExceedMaxLines;
        preview.dispose();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('简介', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              widget.description,
              style: style,
              maxLines: _expanded ? null : _previewLines,
              overflow:
                  _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            ),
            if (canExpand)
              TextButton.icon(
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                ),
                label: Text(_expanded ? '收起简介' : '展开简介'),
              ),
          ],
        );
      },
    );
  }
}

class _EpisodeThumbCard extends StatelessWidget {
  final String title;
  final int index;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback onDownload;

  const _EpisodeThumbCard({
    required this.title,
    required this.index,
    required this.isCurrent,
    required this.onTap,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = title.isEmpty ? '第 ${index + 1} 集' : title;
    return SizedBox(
      width: 158,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isCurrent ? colors.primaryContainer : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isCurrent ? colors.primary : colors.outlineVariant,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: label,
                excludeFromSemantics: true,
                child: TextButton(
                  onPressed: onTap,
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                    padding: const EdgeInsetsDirectional.only(
                      start: 10,
                      end: 4,
                    ),
                    foregroundColor:
                        isCurrent
                            ? colors.onPrimaryContainer
                            : colors.onSurface,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: '下载本集',
              iconSize: 16,
              icon: const Icon(Icons.download_outlined),
              onPressed: onDownload,
            ),
          ],
        ),
      ),
    );
  }
}

/// 角色卡：头像 + 角色名 + CV
class _CharacterCard extends StatelessWidget {
  final BangumiCharacter character;

  const _CharacterCard({required this.character});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: 84,
      child: Column(
        children: [
          Container(
            width: 84,
            height: 108,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(6),
            ),
            clipBehavior: Clip.antiAlias,
            child:
                character.imageUrl != null
                    ? BangumiImage(
                      imageUrl: character.imageUrl!,
                      fit: BoxFit.contain,
                      alignment: Alignment.topCenter,
                      errorWidget:
                          (context, url, error) => Icon(
                            Icons.person_outline,
                            color: colorScheme.onSurfaceVariant,
                          ),
                    )
                    : Icon(
                      Icons.person_outline,
                      color: colorScheme.onSurfaceVariant,
                    ),
          ),
          const SizedBox(height: 6),
          Text(
            character.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
          if (character.cv != null)
            Text(
              character.cv!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
