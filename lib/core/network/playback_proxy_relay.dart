import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'windows_proxy.dart';

/// Feeds libmpv HTTP(S) media through the same Dart HTTP policy as the catalog.
/// HLS child URLs are also relayed, so each request can honor proxy bypass rules.
class PlaybackProxyRelay {
  PlaybackProxyRelay({HttpClient? client, bool Function(Uri)? shouldRelay})
    : _client = client,
      _shouldRelay = shouldRelay ?? _policyRequiresRelay;

  static const _playlistLimit = 2 * 1024 * 1024;
  final String _token = List.generate(16, (_) => _randomByte()).join();
  final bool Function(Uri) _shouldRelay;
  HttpClient? _client;
  Future<HttpServer>? _server;
  bool _closed = false;

  static final _random = Random.secure();
  static String _randomByte() =>
      _random.nextInt(256).toRadixString(16).padLeft(2, '0');

  static bool _policyRequiresRelay(Uri uri) {
    if (PlaybackProxy.resolve(uri) != 'DIRECT') return true;
    if (uri.host == 'localhost' ||
        InternetAddress.tryParse(uri.host)?.isLoopback == true) {
      return false;
    }
    // FFmpeg may independently honor inherited proxy variables. Route explicit
    // direct requests through the Dart policy when that environment is present.
    return PlaybackProxy.current.requiresDirectConnection(uri) &&
        Platform.environment.keys.any(
          (key) =>
              key.toLowerCase() == 'http_proxy' ||
              key.toLowerCase() == 'https_proxy',
        );
  }

  Future<String> address(String original) async {
    final uri = Uri.tryParse(original);
    if (uri == null || !_isHttp(uri) || !_shouldRelay(uri)) return original;
    if (_closed) throw StateError('播放连接已关闭');
    final server = await (_server ??= _start());
    return _address(server.port, uri);
  }

  Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => _serve(request, server.port));
    return server;
  }

  bool _isHttp(Uri uri) =>
      (uri.isScheme('http') || uri.isScheme('https')) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  String _address(int port, Uri target) =>
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: port,
        pathSegments: [
          _token,
          base64Url.encode(utf8.encode(target.toString())),
          target.pathSegments.lastOrNull ?? 'media',
        ],
      ).toString();

  bool _playlistPath(Uri uri) {
    final path = uri.path.toLowerCase();
    return path.endsWith('.m3u8') || path.endsWith('.m3u');
  }

  Future<void> _serve(HttpRequest request, int port) async {
    final response = request.response;
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }
    try {
      final path = request.uri.pathSegments;
      if (path.length != 3 || path.first != _token) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final target = Uri.parse(utf8.decode(base64Url.decode(path[1])));
      if (!_isHttp(target)) {
        response.statusCode = HttpStatus.badRequest;
        return;
      }
      final client =
          _client ??=
              HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final upstream = await client.openUrl(request.method, target);
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null && !_playlistPath(target)) {
        upstream.headers.set(HttpHeaders.rangeHeader, range);
      }
      final upstreamResponse = await upstream.close();
      var resolved = target;
      for (final redirect in upstreamResponse.redirects) {
        resolved = resolved.resolveUri(redirect.location);
      }
      response.statusCode = upstreamResponse.statusCode;
      final contentType = upstreamResponse.headers.contentType;
      if (request.method == 'GET' &&
          response.statusCode == HttpStatus.ok &&
          (_playlistPath(resolved) ||
              (contentType?.mimeType.contains('mpegurl') ?? false))) {
        final playlist = BytesBuilder(copy: false);
        await for (final chunk in upstreamResponse) {
          if (playlist.length + chunk.length > _playlistLimit) {
            throw const FormatException('播放列表过大');
          }
          playlist.add(chunk);
        }
        final rewritten = _rewritePlaylist(
          utf8.decode(playlist.takeBytes()),
          resolved,
          port,
        );
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        final payload = utf8.encode(rewritten);
        response.contentLength = payload.length;
        response.add(payload);
        return;
      }
      if (contentType != null) response.headers.contentType = contentType;
      for (final name in [
        'accept-ranges',
        HttpHeaders.contentRangeHeader,
        HttpHeaders.etagHeader,
      ]) {
        final value = upstreamResponse.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      if (upstreamResponse.compressionState ==
          HttpClientResponseCompressionState.notCompressed) {
        response.contentLength = upstreamResponse.contentLength;
      }
      if (request.method == 'GET') {
        await response.addStream(upstreamResponse);
      } else {
        await upstreamResponse.drain<void>();
      }
    } catch (_) {
      try {
        response.statusCode = HttpStatus.badGateway;
      } on StateError {
        // The upstream can disconnect after some of the body was sent.
      }
    } finally {
      try {
        await response.close();
      } catch (_) {
        // The player may have closed a request after seeking or switching.
      }
    }
  }

  String _rewritePlaylist(String text, Uri base, int port) {
    String rewrite(String value) {
      final target = base.resolve(value);
      return _isHttp(target) ? _address(port, target) : value;
    }

    final lines = LineSplitter.split(text)
        .map((line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) return line;
          if (!trimmed.startsWith('#')) return rewrite(trimmed);
          return line.replaceAllMapped(
            RegExp(r'(?<![\w-])URI="([^"]+)"'),
            (match) => 'URI="${rewrite(match[1]!)}"',
          );
        })
        .join('\n');
    return '$lines\n';
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client?.close(force: true);
    final server = _server;
    if (server != null) await (await server).close(force: true);
  }
}
