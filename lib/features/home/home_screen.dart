import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/utils/play_launcher.dart';
import '../../models/history_item.dart';
import '../../models/video_model.dart';
import '../../models/discovery_query.dart';
import '../../providers/discovery_selection_provider.dart';
import '../../providers/home_provider.dart';
import '../../providers/history_provider.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/favorite_tracking_provider.dart';
import '../../providers/scraper_provider.dart';
import '../../services/database_service.dart';
import '../../shared/widgets/poster_card.dart';
import '../search/widgets/catalog_work_dialog.dart';
import '../favorites/favorite_status_dialog.dart';
import 'widgets/category_tabs.dart';
import 'widgets/continue_watching_card.dart';
import 'widgets/discovery_hero.dart';
import 'widgets/discovery_header.dart';
import 'widgets/video_card.dart';
import 'widgets/followed_updates.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _scrollController = ScrollController();
  final _libraryKey = GlobalKey();
  Set<String> _heroIds = {};
  Set<String>? _heroAllowedIds;
  String? _heroScope;

  Future<void> _openLibrary() async {
    final duration =
        MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280);
    var library = _libraryKey.currentContext;
    if (library == null) {
      _scrollController.jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      library = _libraryKey.currentContext;
    }
    if (library != null && library.mounted) {
      Scrollable.ensureVisible(library, duration: duration);
    }
  }

  Future<void> _favorite(VideoModel video) async {
    final database = DatabaseService();
    final saved = database.favoriteForVideo(video);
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
    final id = saved?.id ?? database.favoriteForVideo(video)?.id;
    if (id != null) {
      await ref
          .read(favoriteTrackingProvider.notifier)
          .save(id, selection.status);
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.extentAfter >= 200) return;
    final category = ref.read(discoveryQueryProvider).cacheKey;
    ref.read(categoryFeedProvider(category).notifier).loadMore();
  }

  Future<void> _refresh() {
    ref.invalidate(discoveryNowProvider);
    ref.invalidate(heroCandidatesProvider);
    _heroAllowedIds = null;
    final category = ref.read(discoveryQueryProvider).cacheKey;
    return ref.read(categoryFeedProvider(category).notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(discoveryQueryProvider);
    final selectedCategory = query.cacheKey;
    final state = ref.watch(categoryFeedProvider(selectedCategory));
    final completed = ref.watch(completedDiscoveryIdsProvider);
    final exposure = ref.watch(heroExposureProvider);
    final pool =
        ref.watch(heroCandidatesProvider).valueOrNull ?? <VideoModel>[];
    final scope = '${query.region.name}|${query.day}';
    if (_heroScope != scope) {
      _heroScope = scope;
      _heroAllowedIds = null;
      _heroIds = {};
    }
    if (_heroAllowedIds == null && pool.isNotEmpty) {
      _heroAllowedIds =
          selectHeroCandidates(
            pool,
            now: query.now,
            completed: completed,
            exposures: exposure,
          ).map((work) => work.id).toSet();
    }
    final hero =
        pool
            .where(
              (work) =>
                  (_heroAllowedIds?.contains(work.id) ?? false) &&
                  !completed.contains(work.id),
            )
            .toList();
    final history = ref.watch(historyProvider);
    final colors = Theme.of(context).colorScheme;
    ref.watch(favoritesProvider);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            DiscoveryHeader(
              onDiscover:
                  () => _scrollController.animateTo(
                    0,
                    duration:
                        MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 280),
                    curve: Curves.easeOut,
                  ),
              onLibrary: _openLibrary,
              onRefresh: _refresh,
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      colors.surface,
                      Color.lerp(colors.surface, colors.primaryContainer, .14)!,
                    ],
                  ),
                ),
                child: RefreshIndicator(
                  onRefresh: _refresh,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 720;
                      final inset =
                          (compact ? 16.0 : 24.0) +
                          ((constraints.maxWidth - 1540) / 2).clamp(
                            0.0,
                            double.infinity,
                          );
                      return CustomScrollView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(
                            child:
                                hero.isNotEmpty
                                    ? DiscoveryHero(
                                      videos: hero,
                                      onPresented:
                                          (video) => ref
                                              .read(
                                                heroExposureProvider.notifier,
                                              )
                                              .record(
                                                video.id,
                                                ref.read(discoveryNowProvider),
                                              ),
                                      onBatchChanged: (ids) {
                                        if (mounted &&
                                            (ids.length != _heroIds.length ||
                                                !_heroIds.containsAll(ids))) {
                                          setState(() => _heroIds = ids);
                                        }
                                      },
                                      padding: EdgeInsets.fromLTRB(
                                        inset,
                                        4,
                                        inset,
                                        22,
                                      ),
                                      viewportHeight: constraints.maxHeight,
                                      onOpen:
                                          (video) =>
                                              showCatalogWork(context, video),
                                      onFavorite: _favorite,
                                      isFavorite:
                                          (video) =>
                                              DatabaseService()
                                                  .favoriteForVideo(video) !=
                                              null,
                                    )
                                    : const SizedBox.shrink(),
                          ),
                          if (history.isNotEmpty)
                            SliverToBoxAdapter(
                              child: _continueWatching(
                                context,
                                history,
                                inset: inset,
                                cardWidth:
                                    compact
                                        ? 282
                                        : ((constraints.maxWidth -
                                                    inset * 2 -
                                                    32) /
                                                3)
                                            .clamp(300.0, 480.0),
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: inset),
                              child: const FollowedUpdates(),
                            ),
                          ),
                          DecoratedSliver(
                            decoration: BoxDecoration(
                              color: Color.lerp(
                                colors.surface,
                                colors.primaryContainer,
                                .26,
                              ),
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(26),
                              ),
                            ),
                            sliver: SliverMainAxisGroup(
                              slivers: [
                                SliverToBoxAdapter(
                                  child: KeyedSubtree(
                                    key: _libraryKey,
                                    child: _libraryHeader(
                                      context,
                                      state,
                                      inset,
                                      compact,
                                    ),
                                  ),
                                ),
                                _feed(state, inset),
                                const SliverToBoxAdapter(
                                  child: SizedBox(height: 28),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) => Semantics(
    header: true,
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _libraryHeader(
    BuildContext context,
    CategoryFeedState state,
    double inset,
    bool compact,
  ) {
    final query = ref.watch(discoveryQueryProvider);
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, '为你发现'),
        Text(
          '${query.section.label}${state.fetchedAt == null ? '' : ' · ${state.cached ? '缓存' : '更新'} ${state.fetchedAt!.toLocal().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (state.localCatalogDate case final date?)
          Text('本地作品库 · $date', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
    final categories = CategoryTabs(
      categories: discoveryCategories,
      selectedCategory: query.region.label,
      onCategorySelected: (category) {
        ref.read(selectedCategoryProvider.notifier).state = category;
        ref.read(discoveryRegionProvider.notifier).state = DiscoveryRegion
            .values
            .firstWhere((region) => region.label == category);
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      },
    );
    final sections = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final section in DiscoverySection.values)
          ChoiceChip(
            label: Text(section.label),
            selected: query.section == section,
            onSelected: (_) {
              ref.read(discoverySectionProvider.notifier).state = section;
              if (_scrollController.hasClients) _scrollController.jumpTo(0);
            },
          ),
      ],
    );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: sections,
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 16, inset, 16),
          child:
              compact
                  ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [title, const SizedBox(height: 6), categories],
                  )
                  : Row(
                    children: [
                      Expanded(child: title),
                      SizedBox(
                        width:
                            MediaQuery.textScalerOf(context).scale(130) + 100,
                        child: categories,
                      ),
                    ],
                  ),
        ),
      ],
    );
  }

  Widget _continueWatching(
    BuildContext context,
    List<HistoryItem> history, {
    required double inset,
    required double cardWidth,
  }) {
    final extraLineHeight = (MediaQuery.textScalerOf(context).scale(18) - 18)
        .clamp(0.0, double.infinity);
    final scrollBehavior = ScrollConfiguration.of(context);
    final sources = ref.watch(sourceConfigsProvider);
    final database = DatabaseService();
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 5),
            child: Row(
              children: [
                Expanded(child: _sectionTitle(context, '继续观看')),
                TextButton(
                  onPressed: () => context.go('/history'),
                  child: const Text('观看记录'),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 127 + extraLineHeight * 4,
            child: ScrollConfiguration(
              behavior: scrollBehavior.copyWith(
                dragDevices: {
                  ...scrollBehavior.dragDevices,
                  PointerDeviceKind.mouse,
                },
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 2,
                  ),
                  scrollDirection: Axis.horizontal,
                  itemCount: history.take(12).length,
                  separatorBuilder: (_, __) => const SizedBox(width: 16),
                  itemBuilder: (context, index) {
                    final item = history[index];
                    final sourceId = database.sourceIdForHistory(item);
                    final configuredName =
                        sources
                            .where((source) => source.id == sourceId)
                            .firstOrNull
                            ?.name;
                    return SizedBox(
                      width: cardWidth,
                      child: ContinueWatchingCard(
                        item: item,
                        sourceName: configuredName ?? item.sourceId,
                        onTap:
                            () => resumeFromOriginalSource(context, ref, item),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _feed(CategoryFeedState state, double inset) {
    final notifier = ref.read(categoryFeedProvider(state.category).notifier);
    if (state.isLoading && state.videos.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (state.error != null && state.videos.isEmpty) {
      return _message('作品库加载失败', onRetry: notifier.loadMore);
    }
    if (state.videos.isEmpty) {
      final query = ref.read(discoveryQueryProvider);
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Text('${query.section.label}暂无条目'),
              TextButton(onPressed: notifier.refresh, child: const Text('重试')),
              if (state.localCatalogDate != null)
                const Text('当前目录快照可能未收录完整首播日期'),
              if (query.section == DiscoverySection.seasonal)
                TextButton(
                  onPressed:
                      () =>
                          ref.read(discoverySectionProvider.notifier).state =
                              DiscoverySection.recent,
                  child: const Text('查看近期作品'),
                ),
            ],
          ),
        ),
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        _grid(
          state.videos
              .where(
                (video) =>
                    !_heroIds.contains(video.id) &&
                    !ref.read(completedDiscoveryIdsProvider).contains(video.id),
              )
              .toList(),
          inset,
          local: state.localCatalogDate != null,
        ),
        if (state.isLoading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (state.error != null)
          SliverToBoxAdapter(
            child: Center(
              child: TextButton(
                onPressed: notifier.loadMore,
                child: Text(state.cached ? '更新失败，重试' : '加载更多失败，重试'),
              ),
            ),
          )
        else if (state.localCatalogDate != null && state.hasMore)
          SliverToBoxAdapter(
            child: Center(
              child: TextButton(
                onPressed: notifier.loadMore,
                child: const Text('加载更多作品'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _grid(List<VideoModel> videos, double inset, {required bool local}) {
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      sliver: SliverLayoutBuilder(
        builder:
            (context, constraints) => SliverGrid(
              gridDelegate:
                  local
                      ? localCatalogGridDelegate(context)
                      : posterGridDelegate(
                        context,
                        constraints.crossAxisExtent,
                        maxTileWidth: 215,
                        spacing: 20,
                      ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final video = videos[index];
                if (local) {
                  return LocalCatalogCard(
                    work: video,
                    onOpen: () => showCatalogWork(context, video),
                  );
                }
                return VideoCard(
                  video: video,
                  raised: true,
                  onTap: () => showCatalogWork(context, video),
                );
              }, childCount: videos.length),
            ),
      ),
    );
  }

  Widget _message(String title, {required VoidCallback onRetry}) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onRetry, child: const Text('重试')),
            ],
          ),
        ),
      ),
    );
  }
}
