import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import '../models/video_model.dart';
import '../services/local_catalog.dart';
import '../services/scraper/base_scraper.dart';
import '../services/scraper/lziapi_scraper.dart';
import '../services/scraper/source_config.dart';
import 'bangumi_provider.dart';
import 'scraper_provider.dart';

enum SearchMode { catalog, source, strictSource, allSources }

class SearchPage {
  const SearchPage(
    this.results, {
    this.failedSources = const [],
    this.localCatalogDate,
    this.hasMore,
    this.sourceProgress = const [],
  });

  final List<VideoModel> results;
  final List<String> failedSources;
  final String? localCatalogDate;
  final bool? hasMore;
  final List<SearchSourceProgress> sourceProgress;
}

typedef SearchPageLoader =
    Future<SearchPage> Function(String keyword, {int page});

enum SearchSourceStatus { loading, success, empty, failure }

class SearchSourceProgress {
  const SearchSourceProgress(this.source, this.status);
  final SourceConfig source;
  final SearchSourceStatus status;
}

/// Optional progress preserves compatibility with Future-only loader callers.
typedef IncrementalSearchPageLoader =
    Future<SearchPage> Function(
      String keyword, {
      int page,
      void Function(SearchPage)? onProgress,
      CancelToken? cancelToken,
      Object? session,
    });

Future<SearchPage> loadSearchPage(
  SearchPageLoader loader,
  String keyword, {
  int page = 1,
  void Function(SearchPage)? onProgress,
  CancelToken? cancelToken,
  Object? session,
}) =>
    loader is IncrementalSearchPageLoader
        ? loader(
          keyword,
          page: page,
          onProgress: onProgress,
          cancelToken: cancelToken,
          session: session,
        )
        : cancelToken == null
        ? loader(keyword, page: page)
        : LziApiScraper.withRequestOptions(
          () => loader(keyword, page: page),
          cancelToken: cancelToken,
        );

/// Cancelling a subscription detaches progress and safely absorbs late replies.
Stream<SearchPage> streamSearchPage(
  SearchPageLoader loader,
  String keyword, {
  int page = 1,
}) {
  late StreamController<SearchPage> controller;
  var cancelled = false;
  final token = CancelToken();
  controller = StreamController<SearchPage>(
    onListen: () async {
      try {
        final result = await loadSearchPage(
          loader,
          keyword,
          page: page,
          cancelToken: token,
          session: token,
          onProgress: (update) {
            if (!cancelled) controller.add(update);
          },
        );
        if (!cancelled) controller.add(result);
      } catch (error, stack) {
        if (!cancelled) controller.addError(error, stack);
      } finally {
        if (!cancelled) unawaited(controller.close());
      }
    },
    onCancel: () {
      cancelled = true;
      token.cancel('Source search subscription cancelled');
    },
  );
  return controller.stream;
}

/// Cumulative results preserve source arrival order so visible groups stay put.
IncrementalSearchPageLoader createPlaybackSearchLoader(
  Map<SourceConfig, SearchPageLoader> loaders,
) {
  final sessions = Expando<Map<(String, int), Map<SourceConfig, int?>>>(
    'source cursors',
  );
  final legacyPages = <(String, int), Map<SourceConfig, int?>>{};
  return (keyword, {page = 1, onProgress, cancelToken, session}) async {
    if (loaders.isEmpty) {
      throw ScraperException('请在设置中启用至少一个片源。');
    }
    final sources = loaders.keys.toList(growable: false);
    final pages =
        session == null
            ? legacyPages
            : sessions[session] ??= <(String, int), Map<SourceConfig, int?>>{};
    final positions =
        page == 1
            ? {for (final source in sources) source: 1}
            : pages[(keyword, page)] ??
                {for (final source in sources) source: page};
    final next = <SourceConfig, int?>{};
    final responses = <SourceConfig, SearchPage>{};
    final statuses = {
      for (final source in sources) source: SearchSourceStatus.loading,
    };
    final query = keyword.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    SearchPage snapshot() {
      final matching = <VideoModel>[];
      final related = <VideoModel>[];
      for (final source in responses.keys) {
        for (final video in responses[source]?.results ?? <VideoModel>[]) {
          final title =
              video.title.replaceAll(RegExp(r'\s+'), '').toLowerCase();
          (title.contains(query) ? matching : related).add(video);
        }
      }
      return SearchPage(
        [...matching, ...related],
        failedSources: [
          for (final source in sources)
            if (statuses[source] == SearchSourceStatus.failure) source.name,
        ],
        hasMore: next.values.any((cursor) => cursor != null),
        sourceProgress: [
          for (final source in sources)
            SearchSourceProgress(source, statuses[source]!),
        ],
      );
    }

    onProgress?.call(snapshot());
    await Future.wait(
      sources.map((source) async {
        final cursor = positions[source];
        if (cursor == null) {
          statuses[source] = SearchSourceStatus.empty;
          return;
        }
        final nodeToken = CancelToken();
        if (cancelToken?.isCancelled == true) {
          nodeToken.cancel(cancelToken!.cancelError);
        }
        unawaited(
          cancelToken?.whenCancel.then((error) {
            if (!nodeToken.isCancelled) nodeToken.cancel(error);
          }),
        );
        try {
          final operation = LziApiScraper.withRequestOptions(
            () => loadSearchPage(
              loaders[source]!,
              keyword,
              page: cursor,
              cancelToken: nodeToken,
            ),
            cancelToken: nodeToken,
          );
          final result = await Future.any<SearchPage>([
            operation,
            nodeToken.whenCancel.then<SearchPage>((error) => throw error),
          ]).timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              nodeToken.cancel('Source search timed out');
              throw TimeoutException('Source search timed out');
            },
          );
          responses[source] = result;
          next[source] =
              (result.hasMore ?? result.results.isNotEmpty) ? cursor + 1 : null;
          statuses[source] =
              result.results.isEmpty
                  ? SearchSourceStatus.empty
                  : SearchSourceStatus.success;
        } catch (_) {
          next[source] = cursor;
          statuses[source] = SearchSourceStatus.failure;
        }
        if (cancelToken?.isCancelled != true) onProgress?.call(snapshot());
      }),
    );
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    if (!statuses.values.every(
      (status) => status == SearchSourceStatus.failure,
    )) {
      pages[(keyword, page + 1)] = Map.of(next);
      if (pages.length > 64) pages.remove(pages.keys.first);
    }
    final result = snapshot();
    if (statuses.values.every(
      (status) => status == SearchSourceStatus.failure,
    )) {
      throw ScraperException('所有启用的片源查询失败，请稍后重试。');
    }
    return result;
  };
}

final playbackSearchPageLoaderProvider = Provider<SearchPageLoader>((ref) {
  final sources = ref.watch(enabledSourcesProvider);
  final scrapers = {
    for (final source in sources)
      source: LziApiScraper(
        primary: source,
        fallbacks: const [],
        allowListFallback: false,
        allowDetailPlaybackSubstitution: false,
        animeCatalogOnly: true,
      ),
  };
  return createPlaybackSearchLoader({
    for (final entry in scrapers.entries)
      entry.key:
          (keyword, {page = 1}) async =>
              SearchPage(await entry.value.searchPlayable(keyword, page: page)),
  });
});

/// 搜索状态（支持无限滚动分页）
class SearchState {
  final List<VideoModel> results;
  final bool isLoading;
  final String keyword;
  final int page;
  final bool hasMore;
  final String? error;
  final List<String> failedSources;
  final bool usingPlaybackFallback;
  final String? localCatalogDate;
  final List<SearchSourceProgress> sourceProgress;

  SearchState({
    this.results = const [],
    this.isLoading = false,
    this.keyword = '',
    this.page = 1,
    this.hasMore = true,
    this.error,
    this.failedSources = const [],
    this.usingPlaybackFallback = false,
    this.localCatalogDate,
    this.sourceProgress = const [],
  });

  SearchState copyWith({
    List<VideoModel>? results,
    bool? isLoading,
    String? keyword,
    int? page,
    bool? hasMore,
    String? error,
    bool clearError = false,
    List<String>? failedSources,
    List<SearchSourceProgress>? sourceProgress,
  }) {
    return SearchState(
      results: results ?? this.results,
      isLoading: isLoading ?? this.isLoading,
      keyword: keyword ?? this.keyword,
      page: page ?? this.page,
      hasMore: hasMore ?? this.hasMore,
      error: clearError ? null : (error ?? this.error),
      failedSources: failedSources ?? this.failedSources,
      usingPlaybackFallback: usingPlaybackFallback,
      localCatalogDate: localCatalogDate,
      sourceProgress: sourceProgress ?? this.sourceProgress,
    );
  }
}

/// 搜索 Notifier
class SearchNotifier extends StateNotifier<SearchState> {
  final SearchPageLoader _loadPage;
  final SearchPageLoader? _localCatalog;
  final SearchPageLoader? _playbackFallback;
  late SearchPageLoader _activeLoader = _loadPage;
  int _requestId = 0;
  CancelToken? _cancelToken;
  Object _loaderSession = Object();

  SearchNotifier(BaseScraper scraper) : this.withLoader(scraper.search);

  SearchNotifier.withLoader(
    Future<List<VideoModel>> Function(String keyword, {int page}) load,
  ) : this.withPages(
        (keyword, {page = 1}) async =>
            SearchPage(await load(keyword, page: page)),
      );

  SearchNotifier.withPages(
    this._loadPage, {
    SearchPageLoader? localCatalog,
    SearchPageLoader? playbackFallback,
  }) : _localCatalog = localCatalog,
       _playbackFallback = playbackFallback,
       super(SearchState());

  Future<void> search(String keyword) async {
    final query = keyword.trim();
    if (!mounted || query.isEmpty) return;

    _cancelToken?.cancel('Search replaced');
    _cancelToken = CancelToken();
    _loaderSession = Object();
    final requestId = ++_requestId;
    state = SearchState(isLoading: true, keyword: query);

    try {
      SearchPage page;
      var loader = _loadPage;
      try {
        page = await _load(query, _loadPage, requestId);
      } catch (_) {
        if (!mounted || requestId != _requestId) return;
        SearchPage? localPage;
        final local = _localCatalog;
        if (local != null) {
          try {
            localPage = await local(query, page: 1);
          } catch (_) {
            // The source search is still available if the bundled index fails.
          }
        }
        if (!mounted || requestId != _requestId) return;
        final playback = _playbackFallback;
        if (localPage != null &&
            (localPage.results.isNotEmpty || playback == null)) {
          page = localPage;
          loader = local!;
        } else if (playback != null) {
          page = await _load(
            query,
            playback,
            requestId,
            playbackFallback: true,
          );
          loader = playback;
        } else {
          rethrow;
        }
      }
      // Older requests can still complete after a new search, clear or disposal.
      if (!mounted || requestId != _requestId) return;
      _activeLoader = loader;
      state = SearchState(
        results: page.results,
        isLoading: false,
        keyword: query,
        page: 2,
        hasMore: page.hasMore ?? page.results.isNotEmpty,
        failedSources: page.failedSources,
        usingPlaybackFallback: identical(loader, _playbackFallback),
        localCatalogDate: page.localCatalogDate,
        sourceProgress: page.sourceProgress,
      );
    } catch (e) {
      if (!mounted || requestId != _requestId) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// 加载下一页结果并追加（供列表滚到底部时调用）。
  Future<void> loadMore() async {
    if (!mounted || state.isLoading || !state.hasMore) return;
    final keyword = state.keyword;
    if (keyword.isEmpty) return;

    final requestId = _requestId;
    final requestedPage = state.page;
    _cancelToken?.cancel('Page replaced');
    _cancelToken = CancelToken();
    state = state.copyWith(isLoading: true, clearError: true);

    try {
      final previous = state.results;
      final page = await loadSearchPage(
        _activeLoader,
        keyword,
        page: requestedPage,
        cancelToken: _cancelToken,
        session: _loaderSession,
        onProgress: (update) {
          if (!mounted || requestId != _requestId) return;
          state = state.copyWith(
            results: _append(previous, update.results),
            failedSources: update.failedSources,
            sourceProgress: update.sourceProgress,
          );
        },
      );
      if (!mounted || requestId != _requestId) return;
      final seen = state.results.map((result) => result.id).toSet();
      state = state.copyWith(
        results: [
          ...state.results,
          ...page.results.where((result) => seen.add(result.id)),
        ],
        isLoading: false,
        hasMore: page.hasMore ?? page.results.isNotEmpty,
        failedSources: page.failedSources,
        sourceProgress: page.sourceProgress,
        page: requestedPage + 1,
      );
    } catch (e) {
      if (!mounted || requestId != _requestId) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  static List<VideoModel> _append(
    List<VideoModel> previous,
    List<VideoModel> next,
  ) {
    final seen = previous.map((video) => video.id).toSet();
    return [...previous, ...next.where((video) => seen.add(video.id))];
  }

  Future<SearchPage> _load(
    String query,
    SearchPageLoader loader,
    int requestId, {
    bool playbackFallback = false,
  }) => loadSearchPage(
    loader,
    query,
    cancelToken: _cancelToken,
    session: _loaderSession,
    onProgress: (update) {
      if (!mounted || requestId != _requestId) return;
      state = SearchState(
        keyword: query,
        isLoading: true,
        results: update.results,
        failedSources: update.failedSources,
        sourceProgress: update.sourceProgress,
        usingPlaybackFallback: playbackFallback,
      );
    },
  );

  @override
  void dispose() {
    _cancelToken?.cancel('Search disposed');
    super.dispose();
  }

  void clear() {
    if (!mounted) return;
    _requestId++;
    _cancelToken?.cancel('Search cleared');
    state = SearchState();
  }
}

/// 每次打开搜索都创建独立的查询和分页状态。
final searchProvider = StateNotifierProvider.autoDispose
    .family<SearchNotifier, SearchState, ({Object session, SearchMode mode})>((
      ref,
      args,
    ) {
      if (args.mode == SearchMode.catalog) {
        final catalog = ref.watch(bangumiApiProvider);
        final loadLocalCatalog = ref.watch(localCatalogLoaderProvider);
        return SearchNotifier.withPages(
          (
            String keyword, {
            int page = 1,
            void Function(SearchPage)? onProgress,
            CancelToken? cancelToken,
            Object? session,
          }) => catalog.withRequestOptions(
            () async =>
                SearchPage(await catalog.searchCatalog(keyword, page: page)),
            cancelToken: cancelToken,
            retryUnhealthy: true,
          ),
          localCatalog: (keyword, {page = 1}) async {
            final local = await loadLocalCatalog();
            final results = local.search(keyword, page: page);
            return SearchPage(
              results,
              localCatalogDate: local.snapshotDate,
              hasMore: results.length == LocalCatalog.pageSize,
            );
          },
          playbackFallback: ref.watch(playbackSearchPageLoaderProvider),
        );
      }
      if (args.mode == SearchMode.allSources) {
        return SearchNotifier.withPages(
          ref.watch(playbackSearchPageLoaderProvider),
        );
      }
      final scraper = ref.watch(currentScraperProvider);
      return SearchNotifier(
        args.mode == SearchMode.strictSource &&
                scraper is LziApiScraper &&
                scraper.allowListFallback
            ? LziApiScraper(
              primary: scraper.primary,
              fallbacks: const [],
              allowListFallback: false,
              allowDetailPlaybackSubstitution: false,
              animeCatalogOnly: scraper.animeCatalogOnly,
            )
            : scraper,
      );
    });
