import 'dart:async';
import 'dart:convert';

import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/models/discovery_query.dart';
import 'package:banmaku/providers/home_provider.dart';
import 'package:banmaku/services/catalog_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('旧首屏缓存可以读取，新增记录保留时间并接受有效空页', () async {
    final video = VideoModel(id: 'bangumi:1', title: '缓存');
    SharedPreferences.setMockInitialValues({
      'discovery_first_page_v1.全部': jsonEncode([video.toJson()]),
    });
    final cache = CatalogCache();
    final old = await cache.read('全部');
    expect(old!.videos.single.id, video.id);
    expect(old.fetchedAt, isNull);
    final date = DateTime.utc(2026, 12, 2);
    await cache.save('全部', [], date);
    final updated = await cache.read('全部');
    expect(updated!.videos, isEmpty);
    expect(updated.fetchedAt, date);
  });

  test('缓存先显示，联网失败保留缓存且不被旧归档替换', () async {
    final cache = CatalogCache();
    await cache.save('全部', [
      VideoModel(id: 'cached', title: '缓存'),
    ], DateTime.utc(2026));
    final request = Completer<List<VideoModel>>();
    final notifier = CategoryFeedNotifier(
      (_, {page = 1}) => request.future,
      '全部',
      cache: cache,
      loadLocalPage:
          (_, {page = 1}) async => (
            videos: [VideoModel(id: 'archive', title: '归档')],
            snapshotDate: '2026-11-24',
          ),
    );
    addTearDown(notifier.dispose);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.videos.single.id, 'cached');
    expect(notifier.state.isLoading, isTrue);
    request.completeError(StateError('断网'));
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.videos.single.id, 'cached');
    expect(notifier.state.cached, isTrue);
    expect(notifier.state.isLoading, isFalse);
    expect(notifier.state.error, isNotNull);
  });

  test('损坏缓存不影响读取其他分组', () async {
    SharedPreferences.setMockInitialValues({
      'catalog_page_v2.%E5%85%A8%E9%83%A8': '{',
    });
    final cache = CatalogCache();
    expect(await cache.read('全部'), isNull);
    await cache.save('日本动漫', [
      VideoModel(id: 'good', title: '作品'),
    ], DateTime.utc(2026));
    expect((await cache.read('日本动漫'))!.videos.single.id, 'good');
  });

  test('在线第一页替换缓存，包括有效空页', () async {
    final cache = CatalogCache();
    await cache.save('全部', [
      VideoModel(id: 'stale', title: '旧条目'),
    ], DateTime.utc(2026));
    final request = Completer<List<VideoModel>>();
    final notifier = CategoryFeedNotifier(
      (_, {page = 1}) => request.future,
      '全部',
      cache: cache,
    );
    addTearDown(notifier.dispose);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.videos.single.id, 'stale');
    request.complete([]);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.videos, isEmpty);
    expect(notifier.state.cached, isFalse);
  });

  test('目录缓存按季度筛选和页码隔离，并保留来源元数据', () async {
    final cache = CatalogCache();
    final current =
        DiscoveryQuery(
          section: DiscoverySection.seasonal,
          region: DiscoveryRegion.japanese,
          now: DateTime(2026, 12, 2),
        ).cacheKey;
    final previous =
        DiscoveryQuery(
          section: DiscoverySection.seasonal,
          region: DiscoveryRegion.japanese,
          now: DateTime(2026, 9, 30),
        ).cacheKey;
    final date = DateTime.utc(2026, 12, 2);
    await cache.save(current, [VideoModel(id: 'first', title: '第一页')], date);
    await cache.save(
      current,
      [VideoModel(id: 'second', title: '第二页')],
      date,
      page: 2,
      origin: 'archive',
      snapshotDate: '2026-11-24',
    );
    expect((await cache.read(current))!.videos.single.id, 'first');
    final second = (await cache.read(current, page: 2))!;
    expect(second.videos.single.id, 'second');
    expect(second.origin, 'archive');
    expect(second.snapshotDate, '2026-11-24');
    expect(second.fetchedAt, date);
    expect(second.page, 2);
    expect(second.formatVersion, 3);
    expect(await cache.read(previous, page: 2), isNull);
  });

  test('旧缓存补来源元数据，损坏页只清理自身', () async {
    final cache = CatalogCache();
    SharedPreferences.setMockInitialValues({
      'catalog_page_v2.%E5%85%A8%E9%83%A8': jsonEncode({
        'version': 2,
        'fetchedAt': '2026-12-01T00:00:00.000Z',
        'videos': [VideoModel(id: 'old', title: '旧缓存').toJson()],
      }),
    });
    final old = (await cache.read('全部'))!;
    expect(old.origin, 'unknown');
    expect(old.page, 1);
    expect(old.snapshotDate, isNull);
    await cache.save('日本动漫', [
      VideoModel(id: 'good', title: '正常'),
    ], DateTime.utc(2026));
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getKeys().singleWhere(
      (key) => key.startsWith('catalog_page_v3.'),
    );
    await prefs.setString(key, '{');
    expect(await cache.read('日本动漫'), isNull);
    expect(prefs.containsKey(key), isFalse);
    expect((await cache.read('全部'))!.videos.single.id, 'old');
  });

  test('归档缓存先显示并继续联网校验，失败后分页维持归档来源', () async {
    final cache = CatalogCache();
    await cache.save(
      '全部',
      [VideoModel(id: 'archive-1', title: '归档首屏')],
      DateTime.utc(2026),
      origin: 'archive',
      snapshotDate: '2026-11-24',
    );
    final request = Completer<List<VideoModel>>();
    var calls = 0;
    final localPages = <int>[];
    final notifier = CategoryFeedNotifier(
      (_, {page = 1}) {
        calls++;
        return request.future;
      },
      '全部',
      cache: cache,
      loadLocalPage: (_, {page = 1}) async {
        localPages.add(page);
        return (
          videos: [VideoModel(id: 'archive-$page', title: '归档')],
          snapshotDate: '2026-11-24',
        );
      },
    );
    addTearDown(notifier.dispose);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.state.videos.single.id, 'archive-1');
    expect(calls, 1);
    request.completeError(StateError('离线'));
    await Future<void>.delayed(Duration.zero);
    await notifier.loadMore();
    expect(localPages, [2]);
    expect(notifier.state.videos.map((work) => work.id), [
      'archive-1',
      'archive-2',
    ]);
    expect(notifier.state.localCatalogDate, '2026-11-24');
  });
}
