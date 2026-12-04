import 'dart:io';
import 'dart:convert';
import 'package:banmaku/models/discovery_query.dart';

import 'package:banmaku/services/local_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'offline discovery respects full dates and region before pagination',
    () {
      final rows = [
        {
          'id': 'old',
          'title': 'old',
          'airDate': '2011-10-01',
          'region': '日本动漫',
        },
        {
          'id': 'known',
          'title': 'known',
          'airDate': '2026-10-01',
          'region': '日本动漫',
          'collectionCount': 100,
        },
        {
          'id': 'chinese',
          'title': 'chinese',
          'airDate': '2026-10-01',
          'region': '国产动漫',
          'collectionCount': 200,
        },
        {'id': 'unknown', 'title': 'unknown', 'year': '2026'},
      ];
      final sample = LocalCatalog.decode(
        gzip.encode(
          utf8.encode(jsonEncode({'date': '2026-12-01', 'works': rows})),
        ),
      );
      final query = DiscoveryQuery(
        section: DiscoverySection.seasonal,
        region: DiscoveryRegion.japanese,
        now: DateTime(2026, 12, 2),
      );
      expect(sample.browse(query.cacheKey).map((work) => work.id), ['known']);
      expect(sample.browse(query.cacheKey, page: 2), isEmpty);
    },
  );
  final catalog = LocalCatalog.decode(
    File(LocalCatalog.assetPath).readAsBytesSync(),
  );

  test('随包索引用原名和别名定位真实作品、区分不同季', () {
    expect(catalog.search('进击的巨人').first.id, 'bangumi:55770');
    expect(catalog.search('Attack on Titan').first.id, 'bangumi:55770');
    expect(catalog.search('進撃の巨人').first.id, 'bangumi:55770');
    expect(catalog.search('轻音少女 第二季').first.id, 'bangumi:3774');
    expect(catalog.search('Fate/Zero').first.year, '2011');
    expect(catalog.search('雾山五行').first.year, '2020');
  });

  test('没有在线服务时两个地区仍可浏览，结果分页不重复', () {
    final chinese = catalog.browse('国产动漫');
    final japanese = catalog.browse('日本动漫');
    final next = catalog.browse('全部', page: 2);
    expect(chinese, hasLength(24));
    expect(japanese, hasLength(24));
    expect(next, hasLength(24));
    expect(
      catalog.browse('全部').map((video) => video.id),
      containsAll([chinese.first.id, japanese.first.id]),
    );
    expect(
      catalog
          .browse('全部')
          .map((video) => video.id)
          .toSet()
          .intersection(next.map((video) => video.id).toSet()),
      isEmpty,
    );
  });
}
