import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/video_model.dart';
import '../services/bangumi_api.dart';
import '../services/catalog_cache.dart';
import 'bangumi_provider.dart';

final discoveryCategories = List<String>.unmodifiable([
  '全部',
  ...BangumiApi.browseTags.keys,
]);

typedef DiscoveryPageLoader =
    Future<List<VideoModel>> Function(String category, {int page});

typedef ScopedDiscoveryPageLoader =
    Future<List<VideoModel>> Function(
      String category, {
      int page,
      CancelToken? cancelToken,
      bool retryUnhealthy,
    });

final discoveryPageLoaderProvider = Provider<DiscoveryPageLoader>((ref) {
  final api = ref.watch(bangumiApiProvider);
  return (
    category, {
    page = 1,
    CancelToken? cancelToken,
    bool retryUnhealthy = false,
  }) => api.withRequestOptions(
    () => api.browseCatalog(category, page: page),
    cancelToken: cancelToken,
    retryUnhealthy: retryUnhealthy,
  );
});

final catalogCacheProvider = Provider<CatalogCache>((ref) => CatalogCache());

typedef LocalDiscoveryPage = ({List<VideoModel> videos, String snapshotDate});
typedef LocalDiscoveryPageLoader =
    Future<LocalDiscoveryPage> Function(String category, {int page});

final localDiscoveryPageLoaderProvider = Provider<LocalDiscoveryPageLoader>((
  ref,
) {
  final loadCatalog = ref.watch(localCatalogLoaderProvider);
  final cache = ref.watch(catalogCacheProvider);
  return (category, {page = 1}) async {
    final catalog = await loadCatalog();
    var videos = catalog.browse(category, page: page);
    if (page == 1) {
      // Reuse artwork URLs from a previous online visit when present.
      try {
        final cachedPage = await cache.read(category);
        if (cachedPage != null) {
          final cached = {
            for (final video in cachedPage.videos) video.id: video.cover,
          };
          videos = [
            for (final video in videos) video.copyWith(cover: cached[video.id]),
          ];
        }
      } catch (error) {
        debugPrint('读取封面缓存失败: $error');
      }
    }
    return (videos: videos, snapshotDate: catalog.snapshotDate);
  };
});

/// 当前选中的分类；'全部' 表示首页默认推荐流
final selectedCategoryProvider = StateProvider<String>((ref) => '全部');

/// 分类筛选结果（支持无限滚动分页）
class CategoryFeedState {
  final String category;
  final List<VideoModel> videos;
  final bool isLoading;
  final bool hasMore;
  final int page;
  final String? error;
  final String? localCatalogDate;
  final DateTime? fetchedAt;
  final bool cached;

  const CategoryFeedState({
    required this.category,
    this.videos = const [],
    this.isLoading = false,
    this.hasMore = true,
    this.page = 1,
    this.error,
    this.localCatalogDate,
    this.fetchedAt,
    this.cached = false,
  });

  CategoryFeedState copyWith({
    List<VideoModel>? videos,
    bool? isLoading,
    bool? hasMore,
    int? page,
    String? error,
    bool clearError = false,
    String? localCatalogDate,
    bool clearLocalCatalog = false,
    DateTime? fetchedAt,
    bool? cached,
  }) {
    return CategoryFeedState(
      category: category,
      videos: videos ?? this.videos,
      isLoading: isLoading ?? this.isLoading,
      hasMore: hasMore ?? this.hasMore,
      page: page ?? this.page,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      cached: cached ?? this.cached,
      error: clearError ? null : (error ?? this.error),
      localCatalogDate:
          clearLocalCatalog
              ? null
              : (localCatalogDate ?? this.localCatalogDate),
    );
  }
}

class CategoryFeedNotifier extends StateNotifier<CategoryFeedState> {
  CategoryFeedNotifier(
    this._loadPage,
    String category, {
    this.loadLocalPage,
    this.cache,
  }) : super(CategoryFeedState(category: category)) {
    loadMore();
  }

  final DiscoveryPageLoader _loadPage;
  final LocalDiscoveryPageLoader? loadLocalPage;
  final CatalogCache? cache;
  int _requestId = 0;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel('离开发现页');
    super.dispose();
  }

  Future<void> loadMore() => _load(refresh: false);

  Future<void> refresh() => _load(refresh: true);

  Future<void> _load({required bool refresh}) async {
    if (!mounted || (!refresh && (state.isLoading || !state.hasMore))) return;
    final requestId = refresh ? ++_requestId : _requestId;
    _cancelToken?.cancel('作品列表请求已替换');
    final cancelToken = _cancelToken = CancelToken();
    final requestedPage = refresh ? 1 : state.page;
    state = state.copyWith(isLoading: true, clearError: true);

    if (requestedPage == 1 && state.videos.isEmpty && cache != null) {
      try {
        final saved = await cache!.read(state.category);
        if (!mounted || requestId != _requestId) return;
        if (saved != null) {
          state = state.copyWith(
            videos: saved.videos,
            fetchedAt: saved.fetchedAt,
            localCatalogDate: saved.snapshotDate,
            cached: true,
            page: 2,
            hasMore: saved.videos.isNotEmpty,
          );
        }
      } catch (error) {
        debugPrint('读取作品缓存失败: $error');
      }
    }

    try {
      final category = state.category;
      final loadLocal = loadLocalPage;
      List<VideoModel> videos;
      String? localCatalogDate;
      if (!refresh &&
          requestedPage > 1 &&
          state.localCatalogDate != null &&
          loadLocal != null) {
        final local = await loadLocal(category, page: requestedPage);
        videos = local.videos;
        localCatalogDate = local.snapshotDate;
      } else {
        try {
          final loader = _loadPage;
          videos =
              loader is ScopedDiscoveryPageLoader
                  ? await loader(
                    category,
                    page: requestedPage,
                    cancelToken: cancelToken,
                    retryUnhealthy: refresh,
                  )
                  : await loader(category, page: requestedPage);
        } catch (_) {
          if (!mounted || requestId != _requestId) return;
          if (state.cached) rethrow;
          if (loadLocal == null || requestedPage != 1) rethrow;
          final local = await loadLocal(category, page: requestedPage);
          videos = local.videos;
          localCatalogDate = local.snapshotDate;
        }
      }
      if (!mounted || requestId != _requestId) return;
      final previous = requestedPage == 1 ? const <VideoModel>[] : state.videos;
      final seen = previous.map((video) => video.id).toSet();
      state = state.copyWith(
        videos: [...previous, ...videos.where((video) => seen.add(video.id))],
        isLoading: false,
        hasMore: videos.isNotEmpty,
        page: requestedPage + 1,
        localCatalogDate: localCatalogDate,
        clearLocalCatalog: localCatalogDate == null,
        fetchedAt: localCatalogDate == null ? DateTime.now() : null,
        cached: false,
      );
      if (cache != null) {
        unawaited(
          cache!
              .save(
                category,
                videos,
                state.fetchedAt ?? DateTime.now(),
                page: requestedPage,
                origin: localCatalogDate == null ? 'bangumi' : 'archive',
                snapshotDate: localCatalogDate,
              )
              .catchError((Object error) {
                debugPrint('保存作品缓存失败: $error');
              }),
        );
      }
    } catch (e) {
      if (!mounted || requestId != _requestId) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

final categoryFeedProvider = StateNotifierProvider.family<
  CategoryFeedNotifier,
  CategoryFeedState,
  String
>((ref, category) {
  return CategoryFeedNotifier(
    ref.watch(discoveryPageLoaderProvider),
    category,
    loadLocalPage: ref.watch(localDiscoveryPageLoaderProvider),
    cache: ref.watch(catalogCacheProvider),
  );
});
