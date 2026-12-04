import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:banmaku/services/catalog_diagnostics.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.status, this.bytes, this.type);
  final int status;
  final List<int> bytes;
  final String type;
  RequestOptions? request;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    return ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        Headers.contentTypeHeader: [type],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'API diagnostics issue a real search body and accept valid empty results',
    () async {
      final adapter = _Adapter(
        200,
        utf8.encode('{"data":[]}'),
        'application/json',
      );
      final diagnostics = CatalogDiagnostics(
        clientFactory: (_) => Dio()..httpClientAdapter = adapter,
      );
      final result = await diagnostics.probe(
        CatalogDiagnosticKind.api,
        'https://catalog.test',
      );
      expect(result.success, isTrue);
      expect(result.statusCode, 200);
      expect(result.stage, '搜索响应');
      expect(adapter.request!.method, 'POST');
      expect(adapter.request!.path, '/v0/search/subjects');
      expect(adapter.request!.data['keyword'], '孤独摇滚');
      expect(
        adapter.request!.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('authorization')),
      );
    },
  );
  test('200 HTML is not valid catalog data or a decoded image', () async {
    for (final kind in CatalogDiagnosticKind.values) {
      final adapter = _Adapter(
        200,
        utf8.encode('<html>error</html>'),
        'text/html',
      );
      final result = await CatalogDiagnostics(
        clientFactory: (_) => Dio()..httpClientAdapter = adapter,
      ).probe(kind, 'https://catalog.test');
      expect(result.success, isFalse);
      expect(result.statusCode, 200);
      expect(result.stage, kind == CatalogDiagnosticKind.api ? '搜索响应' : '图片解码');
    }
  });
  test(
    'failed HTTP response reports exact status without claiming success',
    () async {
      final adapter = _Adapter(403, utf8.encode('blocked'), 'text/plain');
      final result = await CatalogDiagnostics(
        clientFactory: (_) => Dio()..httpClientAdapter = adapter,
      ).probe(CatalogDiagnosticKind.api, 'https://catalog.test');
      expect(result.success, isFalse);
      expect(result.statusCode, 403);
      expect(result.stage, 'HTTP 响应');
      expect(result.endpoint, 'https://catalog.test/v0/search/subjects');
    },
  );
  test('image success requires downloading and decoding image bytes', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff405080), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(2, 2);
    picture.dispose();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final adapter = _Adapter(200, bytes!.buffer.asUint8List(), 'image/png');
    final result = await CatalogDiagnostics(
      clientFactory: (_) => Dio()..httpClientAdapter = adapter,
    ).probe(CatalogDiagnosticKind.image, 'https://images.test');
    expect(result.success, isTrue);
    expect(result.stage, '图片解码');
    expect(result.detail, contains('2 × 2'));
    expect(adapter.request!.path, CatalogDiagnostics.sampleImagePath);
    expect(adapter.request!.headers['Range'], startsWith('bytes=0-'));
  });
  test(
    'malformed JSON retains HTTP status and response parsing stage',
    () async {
      final adapter = _Adapter(
        200,
        utf8.encode('{not json'),
        'application/json',
      );
      final result = await CatalogDiagnostics(
        clientFactory: (_) => Dio()..httpClientAdapter = adapter,
      ).probe(CatalogDiagnosticKind.api, 'https://catalog.test');
      expect(result.success, isFalse);
      expect(result.statusCode, 200);
      expect(result.stage, '搜索响应');
      expect(result.detail, '服务响应格式不正确');
    },
  );
  test('diagnostics bound downloaded response bytes', () async {
    for (final kind in CatalogDiagnosticKind.values) {
      final adapter = _Adapter(
        200,
        List.filled(CatalogDiagnostics.maxImageBytes + 1, 65),
        'application/octet-stream',
      );
      final result = await CatalogDiagnostics(
        clientFactory: (_) => Dio()..httpClientAdapter = adapter,
      ).probe(kind, 'https://catalog.test');
      expect(result.success, isFalse);
      expect(result.detail, contains('2 MB'));
      expect(result.stage, kind == CatalogDiagnosticKind.api ? '搜索响应' : '图片下载');
    }
  });
}
