import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/services/bangumi_api.dart';
import 'package:banmaku/models/discovery_query.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.responses);

  /// path → (status, body)
  final Map<String, (int, Object?)> responses;
  final List<String> requests = [];
  final requestOptions = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requests.add(path);
    requestOptions.add(options);
    final response = responses[path];
    if (response == null) {
      return ResponseBody.fromString(
        jsonEncode({'error': 'not found'}),
        404,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    final (status, body) = response;
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _searchResponse(List<Map<String, dynamic>> subjects) {
  return {
    'data': [
      for (final subject in subjects)
        {
          'id': subject['id'],
          'name': subject['name'],
          'name_cn': subject['name_cn'],
          'date': subject['date'],
          'type': 2,
        },
    ],
  };
}

Map<String, dynamic> _subjectResponse(int id) {
  return {
    'id': id,
    'name': 'QA Sample',
    'name_cn': 'QA 样本',
    'date': '2024-01-01',
    'rating': {'score': 8.6, 'total': 1234},
    'infobox': [
      {'key': '导演', 'value': 'QA Director'},
      {'key': '动画制作', 'value': 'QA Studio'},
      {'key': '放送开始', 'value': '2024-01-01'},
    ],
  };
}

BangumiApi _api(_FakeAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return BangumiApi(dio: dio);
}

void main() {
  test(
    'discovery filters dates before popularity sorting and requests one combined page',
    () async {
      final adapter = _FakeAdapter({
        '/v0/search/subjects': (
          200,
          {
            'data': [
              {'id': 1, 'type': 2, 'name': 'old', 'date': '2011-01-01'},
              {
                'id': 2,
                'type': 2,
                'name': 'season',
                'date': '2026-10-02',
                'collection': {'collect': 500, 'doing': 50},
                'rating': {'score': 8, 'total': 100},
              },
              {'id': 3, 'type': 2, 'name': 'future', 'date': '2026-12-03'},
              {'id': 4, 'type': 2, 'name': 'partial', 'date': '2026-10'},
              {'id': 5, 'type': 2, 'name': 'impossible', 'date': '2026-11-31'},
            ],
          },
        ),
      });
      final query = DiscoveryQuery(
        section: DiscoverySection.seasonal,
        now: DateTime(2026, 12, 2),
      );
      final works = await _api(adapter).browseCatalog(query.cacheKey);
      expect(works.map((work) => work.id), ['bangumi:2']);
      expect(works.single.airDate, DateTime(2026, 10, 2));
      expect(works.single.collectionCount, 550);
      expect(works.single.ratingCount, 100);
      final request = adapter.requestOptions.single;
      expect(request.data['sort'], 'heat');
      expect(request.data['filter']['air_date'], [
        '>=2026-10-01',
        '<=2026-12-02',
      ]);
    },
  );
  test(
    'uninjected origin uses mirror first and sends no account headers',
    () async {
      final mirror = _FakeAdapter({
        '/v0/search/subjects': (200, {'data': []}),
      });
      final api = BangumiApi(mirrorDio: Dio()..httpClientAdapter = mirror);
      expect(await api.searchCatalog('新安装'), isEmpty);
      expect(mirror.requests, ['/v0/search/subjects']);
      final headers = mirror.requestOptions.single.headers;
      expect(
        headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('cookie')),
      );
    },
  );

  test(
    'request scope cancels before dispatch and can manually reprobe failed nodes',
    () async {
      const path = '/v0/search/subjects';
      final origin = _FakeAdapter({path: (503, null)});
      final mirror = _FakeAdapter({path: (503, null)});
      final api = BangumiApi(
        dio: Dio()..httpClientAdapter = origin,
        mirrorDio: Dio()..httpClientAdapter = mirror,
      );
      final cancel = CancelToken()..cancel();
      await expectLater(
        api.withRequestOptions(
          () => api.searchCatalog('取消'),
          cancelToken: cancel,
        ),
        throwsA(isA<DioException>()),
      );
      expect(origin.requests, isEmpty);
      await expectLater(api.searchCatalog('失败'), throwsA(isA<DioException>()));
      expect(origin.requests, [path]);
      origin.responses[path] = (200, {'data': []});
      expect(
        await api.withRequestOptions(
          () => api.searchCatalog('手动重试'),
          retryUnhealthy: true,
        ),
        isEmpty,
      );
      expect(origin.requests, [path, path]);
    },
  );

  test('原站故障时镜像接管作品搜索和角色资料', () async {
    const search = '/v0/search/subjects';
    const subject = '/v0/subjects/1424';
    final origin = _FakeAdapter({search: (503, null)});
    final mirror = _FakeAdapter({
      search: (
        200,
        {
          'data': [
            {
              'id': 1424,
              'name_cn': '轻音少女',
              'type': 2,
              'images': {
                'common': 'https://bgmimg.anibt.net/pic/cover/l/1424.jpg',
              },
            },
          ],
        },
      ),
      subject: (200, _subjectResponse(1424)),
      '$subject/characters': (200, []),
    });
    final api = BangumiApi(
      dio: Dio()..httpClientAdapter = origin,
      mirrorDio: Dio()..httpClientAdapter = mirror,
    );
    final work = (await api.searchCatalog('轻音少女', page: 2)).single;
    expect(work.id, 'bangumi:1424');
    expect(Uri.parse(work.cover!).host, 'bgmimg.anibt.net');
    expect(mirror.requestOptions.first.uri.queryParameters['offset'], '20');
    expect(mirror.requestOptions.first.method, 'POST');
    expect((await api.lookup(work.title, subjectId: 1424)).info?.score, 8.6);
    expect(origin.requests, [search]);
    expect(mirror.requests, [search, subject, '$subject/characters']);
  });

  test('原站返回有效空页时保留空页，镜像不重复接收搜索词', () async {
    const search = '/v0/search/subjects';
    final origin = _FakeAdapter({
      search: (200, {'data': []}),
    });
    final mirror = _FakeAdapter({});
    final api = BangumiApi(
      dio: Dio()..httpClientAdapter = origin,
      mirrorDio: Dio()..httpClientAdapter = mirror,
    );
    expect(await api.searchCatalog('没有匹配'), isEmpty);
    expect(mirror.requests, isEmpty);
  });

  test('发现页用两种地区标签分页，全部合并时去除重复作品', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (
        200,
        {
          'data': [
            {'id': 123, 'name_cn': '条目', 'type': 2},
          ],
        },
      ),
    });
    final api = _api(adapter);
    final works = await api.browseCatalog('全部', page: 2);
    expect(works.single.id, 'bangumi:123');
    expect(adapter.requestOptions, hasLength(2));
    expect(
      adapter.requestOptions.map((request) => request.data['filter']['tag']),
      unorderedEquals([
        ['国产'],
        ['日本'],
      ]),
    );
    for (final request in adapter.requestOptions) {
      expect(request.uri.queryParameters, {'limit': '10', 'offset': '10'});
      expect(request.data, containsPair('keyword', ''));
      expect(request.data, containsPair('sort', 'heat'));
    }
    await api.browseCatalog('日本动漫', page: 3);
    final japanese = adapter.requestOptions.last;
    expect(japanese.uri.queryParameters, {'limit': '20', 'offset': '40'});
    expect(japanese.data['filter']['tag'], ['日本']);
  });

  test('作品库搜索保留官方相关顺序、动画元数据和分页参数', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (
        200,
        {
          'data': [
            {
              'id': 575057,
              'name': '異世界のんびり農家２',
              'name_cn': '异世界悠闲农家 第二季',
              'type': 2,
              'date': '2026-04-06',
              'images': {'common': 'https://example.test/s2.jpg'},
              'meta_tags': ['奇幻', '日常'],
              'summary': '第二季简介',
              'rating': {'score': 6.4},
            },
            {'id': 1, 'name': '漫画', 'type': 1},
            {'id': 2, 'name': '成年条目', 'type': 2, 'nsfw': true},
            {'id': 376137, 'name': '異世界のんびり農家', 'type': 2},
          ],
        },
      ),
    });
    final works = await _api(adapter).searchCatalog('  异世界悠闲农家  ', page: 2);
    expect(works.map((work) => work.id), ['bangumi:575057', 'bangumi:376137']);
    expect(works.first.title, '异世界悠闲农家 第二季');
    expect(works.first.year, '2026');
    expect(works.first.cover, 'https://example.test/s2.jpg');
    expect(works.first.genre, '奇幻、日常');
    expect(works.first.description, '第二季简介');
    expect(works.first.rating, 6.4);
    expect(works.first.episodes, isNull);
    expect(works.last.title, '異世界のんびり農家');
    final request = adapter.requestOptions.single;
    expect(request.uri.queryParameters, {'limit': '20', 'offset': '20'});
    expect(request.data, {
      'keyword': '异世界悠闲农家',
      'sort': 'match',
      'filter': {
        'type': [2],
        'nsfw': false,
      },
    });
  });

  test('R7：多个候选中按相似度选择，不直接取首项', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (
        200,
        _searchResponse([
          {
            'id': 1,
            'name': 'QA Sample',
            'name_cn': 'QA 样本',
            'date': '2020-01-01',
          },
          {
            'id': 2,
            'name': 'QA Sample Season 2',
            'name_cn': 'QA 样本 第二季',
            'date': '2024-01-01',
          },
        ]),
      ),
      '/v0/subjects/2': (200, _subjectResponse(2)),
      '/v0/subjects/2/characters': (
        200,
        [
          {'name': 'QA 主角', 'images': {}, 'actors': []},
        ],
      ),
    });
    final api = _api(adapter);

    final info = await api.fetchInfo('QA 样本 第二季');
    expect(info, isNotNull);
    expect(info!.subjectId, 2);
    expect(info.matchedTitle, isNotNull);
  });

  test('R7：相似度不足返回 null，不再硬用无关首项', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (
        200,
        _searchResponse([
          {'id': 9, 'name': '完全无关的动画', 'name_cn': '', 'date': '2019-01-01'},
        ]),
      ),
      '/v0/subjects/9': (200, _subjectResponse(9)),
    });
    final api = _api(adapter);

    expect(await api.fetchInfo('QA 样本 第二季'), isNull);
  });

  test('R7：手动指定 subjectId 时跳过搜索并直接拉取', () async {
    final adapter = _FakeAdapter({
      '/v0/subjects/777': (200, _subjectResponse(777)),
      '/v0/subjects/777/characters': (200, []),
    });
    final api = _api(adapter);

    final info = await api.fetchInfo('任意标题', subjectId: 777);
    expect(info, isNotNull);
    expect(info!.subjectId, 777);
    expect(info.score, 8.6);
    expect(info.staff.map((s) => s.role), contains('导演'));
    expect(adapter.requests, contains('/v0/subjects/777'));
    expect(adapter.requests, isNot(contains('/v0/search/subjects')));
  });

  test('R7：角色接口失败时仍返回评分/制作人员（部分降级）', () async {
    final adapter = _FakeAdapter({
      '/v0/subjects/5': (200, _subjectResponse(5)),
      '/v0/subjects/5/characters': (500, {'error': 'server error'}),
    });
    final api = _api(adapter);

    final info = await api.fetchInfo('QA 样本', subjectId: 5);
    expect(info, isNotNull);
    expect(info!.score, 8.6);
    expect(info.staff, isNotEmpty);
    expect(info.characters, isEmpty);
  });

  test('R7：主体接口失败返回 null，不抛异常', () async {
    final adapter = _FakeAdapter({
      '/v0/subjects/6': (500, {'error': 'server error'}),
    });
    final api = _api(adapter);
    expect(await api.fetchInfo('QA 样本', subjectId: 6), isNull);
  });

  test('R7：明确季号冲突的候选被排除，只用第一季候选时返回 null', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (
        200,
        _searchResponse([
          {
            'id': 11,
            'name': 'QA Sample',
            'name_cn': 'QA 样本 第一季',
            'date': '2020-01-01',
          },
        ]),
      ),
      '/v0/subjects/11': (200, _subjectResponse(11)),
    });
    final api = _api(adapter);

    expect(await api.fetchInfo('QA 样本 第二季'), isNull);
    // 不应请求被排除的第一季资料。
    expect(adapter.requests, isNot(contains('/v0/subjects/11')));
  });

  test('R7：同名不同年份候选无法唯一确定时不自动取首项', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (
        200,
        _searchResponse([
          {
            'id': 21,
            'name': 'QA Sample',
            'name_cn': 'QA 样本',
            'date': '2015-01-01',
          },
          {
            'id': 22,
            'name': 'QA Sample',
            'name_cn': 'QA 样本',
            'date': '2024-01-01',
          },
        ]),
      ),
      '/v0/subjects/21': (200, _subjectResponse(21)),
      '/v0/subjects/22': (200, _subjectResponse(22)),
    });
    final api = _api(adapter);

    expect(await api.fetchInfo('QA 样本'), isNull);
  });

  test('P1：搜索网络失败返回不可用（详情页可重试），而不是无匹配', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (500, {'error': 'timeout'}),
    });
    final api = _api(adapter);

    final result = await api.lookup('QA 样本');
    expect(result.status, BangumiLookupStatus.unavailable);
    expect(result.info, isNull);
  });

  test('P1：空候选返回无匹配（详情页可手选）', () async {
    final adapter = _FakeAdapter({
      '/v0/search/subjects': (200, _searchResponse(const [])),
    });
    final api = _api(adapter);

    final result = await api.lookup('QA 样本');
    expect(result.status, BangumiLookupStatus.noMatch);
    expect(result.info, isNull);
  });

  test('P1：主体可用但角色接口失败时返回部分资料', () async {
    final adapter = _FakeAdapter({
      '/v0/subjects/5': (200, _subjectResponse(5)),
      '/v0/subjects/5/characters': (500, {'error': 'server error'}),
    });
    final api = _api(adapter);

    final result = await api.lookup('QA 样本', subjectId: 5);
    expect(result.status, BangumiLookupStatus.success);
    expect(result.partial, isTrue);
    expect(result.info!.score, 8.6);
    expect(result.info!.staff, isNotEmpty);
    expect(result.info!.characters, isEmpty);
  });

  test('P2：角色字段格式异常时只降级角色，保留主体评分/制作人员', () async {
    final adapter = _FakeAdapter({
      '/v0/subjects/8': (200, _subjectResponse(8)),
      '/v0/subjects/8/characters': (
        200,
        [
          {
            'name': 'QA 主角',
            'images': {},
            // actors 应为数组，这里故意给对象触发解析异常。
            'actors': {'name': 'QA CV'},
          },
        ],
      ),
    });
    final api = _api(adapter);

    final result = await api.lookup('QA 样本', subjectId: 8);
    expect(result.status, BangumiLookupStatus.success);
    expect(result.partial, isTrue);
    expect(result.info!.score, 8.6);
    expect(result.info!.staff, isNotEmpty);
    expect(result.info!.characters, isEmpty);
  });
  test('P1：主体接口失败返回不可用', () async {
    final adapter = _FakeAdapter({
      '/v0/subjects/6': (500, {'error': 'server error'}),
    });
    final api = _api(adapter);

    final result = await api.lookup('QA 样本', subjectId: 6);
    expect(result.status, BangumiLookupStatus.unavailable);
  });
}
