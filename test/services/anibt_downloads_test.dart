import 'dart:convert';
import 'dart:io';

import 'package:banmaku/services/anibt_downloads.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('从固定 AniBT 端点保存种子，错误响应不会写入文件', () async {
    final directory = await Directory.systemTemp.createTemp('banmaku_torrent_');
    addTearDown(() => directory.delete(recursive: true));
    final payload = ascii.encode('d4:infod4:name10:sample.binee');
    var contentType = 'application/x-bittorrent';
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(
            request.uri.toString(),
            'https://anibt.net/api/torrent/rel_SAMPLE.torrent',
          );
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              headers: Headers.fromMap({
                Headers.contentTypeHeader: [contentType],
              }),
              data: payload,
            ),
          );
        },
      ),
    );
    final service = AniBtDownloads(dio: dio);
    final file = await service.saveTorrent('rel_SAMPLE', directory.path);
    expect(file.uri.pathSegments.last, 'rel_SAMPLE.torrent');
    expect(await file.readAsBytes(), payload);

    contentType = 'text/html';
    await expectLater(
      service.saveTorrent('rel_SAMPLE', directory.path),
      throwsFormatException,
    );
    expect(await file.readAsBytes(), payload);
    expect(await file.parent.list().length, 1);
    await expectLater(
      service.saveTorrent('../outside', directory.path),
      throwsArgumentError,
    );
  });

  test('按准确作品 ID 查询资源，高清优先，过滤无效链接和重复条目', () async {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(
            request.uri.toString(),
            'https://anibt.net/api/anime/groups?bgmId=543360',
          );
          handler.resolve(
            Response(
              requestOptions: request,
              data: {
                'ok': true,
                'data': {
                  'bgmId': 543360,
                  'groups': [
                    {
                      'name': '字幕组',
                      'items': [
                        _release('rel_LOW', '720p'),
                        _release('rel_FHD', '1080p'),
                        _release('rel_UHD', '4K'),
                        _release('rel_UHD', '4K'),
                        _release('../bad', '4K'),
                        {
                          ..._release('rel_NO_LINK', '4K'),
                          'magnet': 'https://example.test/',
                          'torrentStorageId': null,
                        },
                      ],
                    },
                  ],
                },
              },
            ),
          );
        },
      ),
    );
    final results = await AniBtDownloads(dio: dio).find(543360);
    expect(results.map((release) => release.id), [
      'rel_UHD',
      'rel_FHD',
      'rel_LOW',
    ]);
    expect(results.first.group, '字幕组');
    expect(results.first.torrent!.host, 'anibt.net');
    expect(results.first.magnet!.scheme, 'magnet');
    expect(results.first.episode, '01');
  });
}

Map<String, Object?> _release(String id, String resolution) => {
  'releaseId': id,
  'title': '示例版本',
  'resolution': resolution,
  'episodeKey': '01',
  'size': 1234,
  'torrentStorageId': 'resource-id',
  'magnet': 'magnet:?xt=urn:btih:1234567890123456789012345678901234567890',
};
