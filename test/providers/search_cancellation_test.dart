import 'package:banmaku/providers/bangumi_provider.dart';
import 'package:banmaku/services/bangumi_api.dart';
import 'package:banmaku/services/catalog_transport.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/core/network/http_client.dart';
import 'package:banmaku/providers/scraper_provider.dart';
import 'package:banmaku/providers/search_provider.dart';
import 'package:banmaku/services/scraper/source_config.dart';

class _CancellationAdapter implements HttpClientAdapter {
  final started = Completer<void>();
  final cancelled = <RequestOptions>[];
  final requests = <RequestOptions>[];
  bool holdCategories = false;
  bool firstCategory = true;
  bool holdAll = true;
  ResponseBody body(Object data) => ResponseBody.fromString(
    jsonEncode(data),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final category = options.queryParameters['ac'] == 'list';
    if (holdAll || (holdCategories && category && firstCategory)) {
      firstCategory = false;
      if (!started.isCompleted) started.complete();
      await cancelFuture;
      cancelled.add(options);
      return ResponseBody.fromString('cancelled', 499);
    }
    if (category) {
      return body({
        'code': 1,
        'list': [],
        'class': [
          {'type_name': '日本动漫', 'type_id': 40},
        ],
      });
    }
    return body({
      'code': 1,
      'pagecount': 1,
      'list': [
        {
          'vod_id': 1,
          'vod_name': '新查询',
          'vod_area': '日本',
          'type_id': 40,
          'vod_play_url': r'第1集$https://media.test/1.m3u8',
        },
      ],
    });
  }

  @override
  void close({bool force = false}) {}
}

class _CatalogResponses extends _CancellationAdapter {
  bool hold = true;
  bool fail = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (hold) {
      if (!started.isCompleted) started.complete();
      await cancelFuture;
      cancelled.add(options);
      return ResponseBody.fromString('cancelled', 499);
    }
    if (fail) return ResponseBody.fromString('unavailable', 503);
    return body({'total': 0, 'data': []});
  }
}

void main() {
  late _CancellationAdapter adapter;
  late ProviderContainer container;
  setUp(() {
    final dio = HttpClient().dio;
    final original = dio.httpClientAdapter;
    adapter = _CancellationAdapter();
    dio.httpClientAdapter = adapter;
    addTearDown(() => dio.httpClientAdapter = original);
    container = ProviderContainer(
      overrides: [
        enabledSourcesProvider.overrideWithValue([
          const SourceConfig(
            id: 'cancel',
            name: '取消测试源',
            baseUrl: 'https://cancel.test/api.php',
          ),
        ]),
      ],
    );
    addTearDown(container.dispose);
  });

  SearchNotifier catalogSearch(_CatalogResponses responses) {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.bgm.tv'))
      ..httpClientAdapter = responses;
    final api = BangumiApi(
      transport: CatalogTransport(
        origin: dio,
        includeMirror: false,
        persistHealth: false,
      ),
    );
    final scoped = ProviderContainer(
      overrides: [
        bangumiApiProvider.overrideWithValue(api),
        localCatalogLoaderProvider.overrideWithValue(
          () async => throw StateError('no local catalog'),
        ),
        playbackSearchPageLoaderProvider.overrideWithValue(
          (_, {page = 1}) async => const SearchPage([]),
        ),
      ],
    );
    addTearDown(scoped.dispose);
    final provider = searchProvider((
      session: Object(),
      mode: SearchMode.catalog,
    ));
    scoped.listen(provider, (_, _) {});
    return scoped.read(provider.notifier);
  }

  test('clearing catalog search cancels its transport adapter', () async {
    final responses = _CatalogResponses();
    final notifier = catalogSearch(responses);
    final search = notifier.search('旧查询');
    await responses.started.future;
    notifier.clear();
    await search;
    await Future<void>.delayed(Duration.zero);
    expect(responses.cancelled, hasLength(1));
    expect(notifier.state.keyword, isEmpty);
    expect(notifier.state.usingPlaybackFallback, isFalse);
  });

  test(
    'explicit catalog retry probes a source while it is in backoff',
    () async {
      final responses =
          _CatalogResponses()
            ..hold = false
            ..fail = true;
      final notifier = catalogSearch(responses);
      await notifier.search('查询');
      expect(notifier.state.usingPlaybackFallback, isTrue);
      final failedCount = responses.requests.length;
      responses.fail = false;
      await notifier.search('查询');
      expect(responses.requests.length, greaterThan(failedCount));
      expect(notifier.state.usingPlaybackFallback, isFalse);
      expect(notifier.state.error, isNull);
    },
  );

  test(
    'clear cancels the adapter request rather than only suppressing results',
    () async {
      final notifier = SearchNotifier.withPages(
        container.read(playbackSearchPageLoaderProvider),
      );
      addTearDown(notifier.dispose);
      final search = notifier.search('旧查询');
      await adapter.started.future;
      notifier.clear();
      await search;
      await Future<void>.delayed(Duration.zero);
      expect(adapter.cancelled, hasLength(1));
      expect(notifier.state.keyword, isEmpty);
      expect(notifier.state.error, isNull);
    },
  );

  test(
    'new query does not reuse another query cancelled category lookup',
    () async {
      adapter
        ..holdAll = false
        ..holdCategories = true;
      final notifier = SearchNotifier.withPages(
        container.read(playbackSearchPageLoaderProvider),
      );
      addTearDown(notifier.dispose);
      final old = notifier.search('旧查询');
      await adapter.started.future;
      await notifier.search('新查询');
      await old;
      expect(adapter.cancelled, hasLength(1));
      expect(
        adapter.requests.where(
          (request) => request.queryParameters['ac'] == 'list',
        ),
        hasLength(2),
      );
      expect(notifier.state.results.single.title, '新查询');
      expect(notifier.state.error, isNull);
    },
  );

  testWidgets('per-source timeout cancels its HTTP request', (tester) async {
    final notifier = SearchNotifier.withPages(
      container.read(playbackSearchPageLoaderProvider),
    );
    addTearDown(notifier.dispose);
    final search = notifier.search('查询');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(adapter.started.isCompleted, isTrue);
    await tester.pump(const Duration(seconds: 10));
    await search;
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(adapter.cancelled, hasLength(1));
    expect(notifier.state.error, isNotNull);
    expect(notifier.state.failedSources, ['取消测试源']);
  });
}
