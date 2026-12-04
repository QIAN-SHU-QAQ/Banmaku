import 'dart:convert';
import 'dart:io';

import 'package:banmaku/core/network/playback_proxy_relay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'relays playlist URLs and preserves byte-range requests to media',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      final paths = <String>[];
      origin.listen((request) async {
        paths.add(request.uri.path);
        if (request.uri.path == '/stream/master.m3u8') {
          request.response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          request.response.write('#EXTM3U\n#EXTINF:2,\nmedia.ts?version=1\n');
        } else if (request.headers.value('range') == 'bytes=1-2') {
          request.response.statusCode = 206;
          request.response.headers.set('content-range', 'bytes 1-2/3');
          request.response.add([2, 3]);
        } else {
          request.response.statusCode = 400;
        }
        await request.response.close();
      });
      final relay = PlaybackProxyRelay(shouldRelay: (_) => true);
      addTearDown(relay.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final input = 'http://127.0.0.1:${origin.port}/stream/master.m3u8';
      final playlistUrl = Uri.parse(await relay.address(input));
      expect(playlistUrl.port, isNot(origin.port));
      final list = await (await client.getUrl(playlistUrl)).close();
      final body = await utf8.decoder.bind(list).join();
      final media = Uri.parse(const LineSplitter().convert(body).last);
      expect(media.port, playlistUrl.port);
      final request = await client.getUrl(media);
      request.headers.set('range', 'bytes=1-2');
      final chunk = await request.close();
      expect(chunk.statusCode, 206);
      expect(chunk.headers.value('content-range'), 'bytes 1-2/3');
      expect(await chunk.expand((bytes) => bytes).toList(), [2, 3]);
      expect(paths, ['/stream/master.m3u8', '/stream/media.ts']);
    },
  );
}
