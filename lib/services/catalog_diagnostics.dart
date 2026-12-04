import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';

import 'catalog_service_settings.dart';
import 'catalog_transport.dart';

enum CatalogDiagnosticKind { api, image }

class CatalogDiagnosticResult {
  const CatalogDiagnosticResult({
    required this.kind,
    required this.endpoint,
    required this.success,
    required this.stage,
    required this.detail,
    required this.elapsed,
    this.statusCode,
  });
  final CatalogDiagnosticKind kind;
  final String endpoint;
  final bool success;
  final String stage;
  final String detail;
  final Duration elapsed;
  final int? statusCode;
}

/// Exercises actual search and image decoding. These results describe public
/// metadata access only; video extraction, segments and playback are separate.
class CatalogDiagnostics {
  CatalogDiagnostics({Dio Function(String)? clientFactory})
    : _clientFactory = clientFactory ?? CatalogTransport.publicClient;
  final Dio Function(String) _clientFactory;
  static const sampleImagePath = '/r/400/pic/cover/l/e2/e7/328609_2EHLJ.jpg';
  static const maxImageBytes = 2 * 1024 * 1024;

  Future<CatalogDiagnosticResult> probe(
    CatalogDiagnosticKind kind,
    String origin, {
    CancelToken? cancelToken,
  }) async {
    final normalized = CatalogServiceSettings.parseOrigin(origin);
    if (normalized == null) {
      throw const FormatException('Invalid catalog origin');
    }
    final path =
        kind == CatalogDiagnosticKind.api
            ? '/v0/search/subjects'
            : sampleImagePath;
    final watch = Stopwatch()..start();
    var stage = '连接';
    int? status;
    var oversized = false;
    final client = _clientFactory(normalized);
    try {
      final transport = CatalogTransport(
        origin: client,
        includeMirror: false,
        persistHealth: false,
      );
      final detail = await transport.request(
        (dio, token) async {
          if (kind == CatalogDiagnosticKind.api) {
            final response = await dio.post(
              path,
              data: {
                'keyword': '孤独摇滚',
                'filter': {
                  'type': [2],
                  'nsfw': false,
                },
              },
              queryParameters: {'limit': 1, 'offset': 0},
              cancelToken: token,
              options: Options(responseType: ResponseType.plain),
              onReceiveProgress: (received, total) {
                if (received > maxImageBytes || total > maxImageBytes) {
                  oversized = true;
                  token.cancel('Catalog sample too large');
                }
              },
            );
            status = response.statusCode;
            stage = '搜索响应';
            final data = jsonDecode(response.data as String);
            if (data is! Map || data['data'] is! List) {
              throw const FormatException('搜索响应缺少作品列表');
            }
            return '搜索接口有效（${(data['data'] as List).length} 条）';
          }
          final response = await dio.get<List<int>>(
            path,
            cancelToken: token,
            options: Options(
              responseType: ResponseType.bytes,
              headers: {
                'Range': 'bytes=0-${maxImageBytes - 1}',
                'Accept': 'image/*',
              },
            ),
            onReceiveProgress: (received, total) {
              if (received > maxImageBytes || total > maxImageBytes) {
                oversized = true;
                token.cancel('Image sample too large');
              }
            },
          );
          status = response.statusCode;
          stage = '图片解码';
          final bytes = response.data;
          if (bytes == null || bytes.isEmpty || bytes.length > maxImageBytes) {
            throw const FormatException('图片样本为空或超过大小限制');
          }
          final codec = await ui.instantiateImageCodec(
            Uint8List.fromList(bytes),
          );
          try {
            final frame = await codec.getNextFrame();
            try {
              return '图片解码成功（${frame.image.width} × ${frame.image.height}）';
            } finally {
              frame.image.dispose();
            }
          } finally {
            codec.dispose();
          }
        },
        cancelToken: cancelToken,
        retryUnhealthy: true,
      );
      return CatalogDiagnosticResult(
        kind: kind,
        endpoint: '$normalized$path',
        success: true,
        stage: stage,
        detail: detail,
        elapsed: watch.elapsed,
        statusCode: status,
      );
    } catch (error) {
      if (error is DioException) status ??= error.response?.statusCode;
      final detail =
          oversized
              ? (kind == CatalogDiagnosticKind.image
                  ? '图片样本超过 2 MB'
                  : '作品响应超过 2 MB')
              : switch (error) {
                DioException(type: DioExceptionType.cancel) => '检查已取消',
                DioException(
                  type: DioExceptionType.connectionTimeout ||
                      DioExceptionType.receiveTimeout ||
                      DioExceptionType.sendTimeout,
                ) =>
                  '请求超时',
                DioException(response: final response?) =>
                  'HTTP ${response.statusCode}',
                DioException() => '连接失败，请检查连接方式和服务地址',
                FormatException() => '服务响应格式不正确',
                _ => stage == '图片解码' ? '图片响应无法解码' : '检查未完成',
              };
      return CatalogDiagnosticResult(
        kind: kind,
        endpoint: '$normalized$path',
        success: false,
        stage:
            oversized
                ? (kind == CatalogDiagnosticKind.image ? '图片下载' : '搜索响应')
                : status == null
                ? stage
                : status! >= 300
                ? 'HTTP 响应'
                : stage,
        detail: detail,
        elapsed: watch.elapsed,
        statusCode: status,
      );
    } finally {
      client.close(force: true);
    }
  }
}
