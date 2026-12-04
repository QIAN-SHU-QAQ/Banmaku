import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:banmaku/app.dart';
import 'package:banmaku/providers/bangumi_provider.dart';
import 'package:banmaku/services/bangumi_api.dart';
import 'package:banmaku/services/local_catalog.dart';
import 'package:banmaku/shared/widgets/poster_card.dart';
import 'package:banmaku/models/discovery_query.dart';
import 'package:banmaku/providers/discovery_selection_provider.dart';

class _RecoveringAdapter implements HttpClientAdapter {
  bool online = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!online) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        'data': [
          {'id': 123, 'name': '恢复成功', 'type': 2, 'date': '2026-10-01'},
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets('首次离线打开显示内置作品库，网络恢复后刷新切回在线结果', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final adapter = _RecoveringAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final local = LocalCatalog.decode(
      File(LocalCatalog.assetPath).readAsBytesSync(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discoveryNowProvider.overrideWithValue(DateTime(2026, 12, 2)),
          bangumiApiProvider.overrideWithValue(BangumiApi(dio: dio)),
          localCatalogLoaderProvider.overrideWithValue(() async => local),
        ],
        child: const BanmakuApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('作品库加载失败'), findsNothing);
    expect(find.text('本地作品库 · ${local.snapshotDate}'), findsOneWidget);
    final seasonal = DiscoveryQuery(
      section: DiscoverySection.seasonal,
      now: DateTime(2026, 12, 2),
    );
    expect(
      find.text(local.browse(seasonal.cacheKey).first.title),
      findsWidgets,
    );
    expect(find.byType(LocalCatalogCard), findsWidgets);

    await tester.tap(find.text('搜索作品'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Attack on Titan');
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(LocalCatalogCard, '进击的巨人'), findsOneWidget);
    expect(find.text('按片源搜索'), findsOneWidget);
    expect(find.text('搜索失败'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    adapter.online = true;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('作品库加载失败'), findsNothing);
    expect(find.text('本地作品库 · ${local.snapshotDate}'), findsNothing);
    expect(find.text('恢复成功'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
