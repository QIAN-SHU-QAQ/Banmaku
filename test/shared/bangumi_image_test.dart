import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:banmaku/shared/widgets/bangumi_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:file/memory.dart';
// CacheManager is the public injection point supplied by cached_network_image.
// ignore: depend_on_referenced_packages
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });
  const origin = 'https://lain.bgm.tv/pic/cover/l/a%20b.jpg?v=2&size=large';
  const mirror =
      'https://bgmimg.anibt.net/pic/cover/l/a%20b.jpg?v=2&size=large';

  test(
    'old origin and mirror retain path and query and share cache identity',
    () {
      expect(bangumiImageCandidates(origin), [mirror, origin]);
      expect(bangumiImageCandidates(mirror), [mirror, origin]);
      expect(bangumiImageCacheKey(origin), origin);
      expect(bangumiImageCacheKey(mirror), origin);
      expect(
        bangumiImageCacheKey(origin.replaceFirst('https:', 'http:')),
        origin,
      );
    },
  );

  test('unrelated and lookalike image hosts are not rewritten', () {
    for (final url in [
      'https://example.test/cover.jpg?a=1',
      'https://lain.bgm.tv.example.test/cover.jpg',
      'https://lain.bgm.tv:8443/cover.jpg',
      'https://user:pass@lain.bgm.tv/cover.jpg',
    ]) {
      expect(bangumiImageCandidates(url), [url]);
      expect(bangumiImageCacheKey(url), url);
    }
  });

  test('configured mirror still recognizes previously saved mirror URLs', () {
    const configured = ['https://images.example.test'];
    expect(bangumiImageCandidates(mirror, origins: configured), [
      origin.replaceFirst('lain.bgm.tv', 'images.example.test'),
      origin,
    ]);
    expect(bangumiImageCacheKey(mirror, origins: configured), origin);
    expect(bangumiImageCandidates(origin, origins: []), [origin]);
    const custom = 'https://images.example.test:8443';
    final customUrl = origin.replaceFirst('https://lain.bgm.tv', custom);
    expect(bangumiImageCacheKey(customUrl, origins: [custom]), origin);
    expect(bangumiImageCandidates(customUrl, origins: [custom]), [
      customUrl,
      origin,
    ]);
  });

  for (final corruptDisk in [false, true]) {
    testWidgets(
      'successful fallback is reused offline for either host (corrupt disk: $corruptDisk)',
      (tester) async {
        final manager = ControlledImageCache(cacheDownloads: corruptDisk);
        CachedNetworkImageProvider.defaultCacheManager = manager;
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(8, 8);
        picture.dispose();
        final png = await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.png),
        );
        image.dispose();
        final file = MemoryFileSystem().file('/cover.png')
          ..writeAsBytesSync(png!.buffer.asUint8List());
        await tester.pumpWidget(
          MaterialApp(
            home: BangumiImage(
              imageUrl: origin,
              errorWidget: (_, __, ___) => const Text('unavailable'),
            ),
          ),
        );
        await tester.pump();
        if (corruptDisk) {
          final bad = MemoryFileSystem().file('/bad.jpg')
            ..writeAsStringSync('<html>HTTP 200 gateway error</html>');
          manager.pending.single.add(
            FileInfo(
              bad,
              FileSource.Online,
              DateTime.now().add(const Duration(days: 1)),
              mirror,
            ),
          );
          for (var i = 0; i < 4 && manager.urls.length < 2; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await tester.pumpAndSettle();
          }
          expect(
            manager.removed,
            [origin],
            reason:
                'corrupt canonical disk entry must be removed before loading original',
          );
          expect(manager.urls, [mirror, origin]);
        } else {
          manager.pending.single.addError(StateError('mirror failed'));
        }
        await tester.pumpAndSettle();
        manager.pending.last.add(
          FileInfo(
            file,
            FileSource.Cache,
            DateTime.now().add(const Duration(days: 1)),
            origin,
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(find.text('unavailable'), findsNothing);
        expect(manager.urls, [mirror, origin]);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          const MaterialApp(home: BangumiImage(imageUrl: mirror)),
        );
        await tester.pumpAndSettle();
        expect(manager.urls, [
          mirror,
          origin,
        ], reason: 'decoded image cache is shared across hosts');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a refresh network error preserves decodable cached artwork', (
    tester,
  ) async {
    final manager = ControlledImageCache(cacheDownloads: true);
    CachedNetworkImageProvider.defaultCacheManager = manager;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(8, 8);
    picture.dispose();
    final png = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.png),
    );
    image.dispose();
    final file = MemoryFileSystem().file('/cached.png')
      ..writeAsBytesSync(png!.buffer.asUint8List());
    await tester.pumpWidget(
      MaterialApp(
        home: BangumiImage(
          imageUrl: origin,
          errorWidget: (_, __, ___) => const Text('unavailable'),
        ),
      ),
    );
    await tester.pump();
    manager.pending.single.add(
      FileInfo(
        file,
        FileSource.Cache,
        DateTime.now().subtract(const Duration(days: 1)),
        mirror,
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    manager.pending.single.addError(const SocketException('offline refresh'));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
    }
    expect(manager.removed, isEmpty);
    expect(manager.files[origin]?.file.path, '/cached.png');
    expect(find.text('unavailable'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tries fallback only after failure, then renders final placeholder',
    (tester) async {
      final manager = ControlledImageCache();
      CachedNetworkImageProvider.defaultCacheManager = manager;
      await tester.pumpWidget(
        MaterialApp(
          home: BangumiImage(
            imageUrl: origin,
            placeholder: (_, __) => const Text('loading'),
            errorWidget: (_, __, ___) => const Text('unavailable'),
          ),
        ),
      );
      await tester.pump();
      expect(manager.urls, [mirror]);
      manager.pending.single.addError(StateError('mirror unavailable'));
      await tester.pumpAndSettle();
      expect(manager.urls, [mirror, origin]);
      expect(manager.keys, [origin, origin]);
      expect(find.text('unavailable'), findsNothing);
      manager.pending.last.addError(StateError('origin unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposing before image failure stops candidate switching', (
    tester,
  ) async {
    final manager = ControlledImageCache();
    CachedNetworkImageProvider.defaultCacheManager = manager;
    await tester.pumpWidget(
      const MaterialApp(home: BangumiImage(imageUrl: origin)),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    manager.pending.single.addError(StateError('late failure'));
    await tester.pumpAndSettle();
    expect(manager.urls, [mirror]);
    expect(tester.takeException(), isNull);
  });
}

class ControlledImageCache implements BaseCacheManager {
  ControlledImageCache({this.cacheDownloads = false});
  final bool cacheDownloads;
  final files = <String, FileInfo>{};
  final removed = <String>[];
  final urls = <String>[];
  final keys = <String?>[];
  final pending = <StreamController<FileResponse>>[];

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    final identity = key ?? url;
    if (files.containsKey(identity)) return Stream.value(files[identity]!);
    urls.add(url);
    keys.add(key);
    final controller = StreamController<FileResponse>();
    pending.add(controller);
    return controller.stream.map((response) {
      if (cacheDownloads && response is FileInfo) files[identity] = response;
      return response;
    });
  }

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => files[key];

  @override
  Future<void> removeFile(String key) async {
    removed.add(key);
    files.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
