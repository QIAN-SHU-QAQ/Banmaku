import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

const _host = 'anibt.net';
final _releaseId = RegExp(r'^rel_[A-Za-z0-9_-]+$');
final _infoHash = RegExp(
  r'^urn:btih:(?:[a-f0-9]{40}|[a-z2-7]{32})$',
  caseSensitive: false,
);

class AniBtRelease {
  const AniBtRelease({
    required this.id,
    required this.title,
    required this.group,
    required this.resolution,
    required this.publishedAt,
    required this.episode,
    required this.size,
    required this.format,
    required this.languages,
    required this.magnet,
    required this.torrent,
  });

  final String id;
  final String title;
  final String? group;
  final String? resolution;
  final int publishedAt;
  final String? episode;
  final int? size;
  final String? format;
  final List<String> languages;
  final Uri? magnet;
  final Uri? torrent;

  int get _height => switch (resolution?.toLowerCase()) {
    '4k' || '2160p' => 2160,
    '1080p' => 1080,
    '720p' => 720,
    '480p' => 480,
    '360p' => 360,
    _ => 0,
  };
}

class AniBtDownloads {
  AniBtDownloads({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 8),
              followRedirects: false,
              headers: {
                'Accept': 'application/json',
                'User-Agent':
                    'Banmaku (https://github.com/QIAN-SHU-QAQ/Banmaku)',
              },
            ),
          );

  final Dio _dio;

  void close() => _dio.close();

  Future<File> saveTorrent(String releaseId, String downloadDirectory) async {
    if (!_releaseId.hasMatch(releaseId)) {
      throw ArgumentError.value(releaseId, 'releaseId');
    }
    final uri = Uri.https(_host, '/api/torrent/$releaseId.torrent');
    final response = await _dio.getUri<List<int>>(
      uri,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {'Accept': 'application/x-bittorrent'},
      ),
    );
    final type =
        response.headers
            .value(Headers.contentTypeHeader)
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
    final bytes = response.data;
    if (type != 'application/x-bittorrent' ||
        bytes == null ||
        bytes.length < 2 ||
        bytes.first != 0x64 ||
        bytes.last != 0x65) {
      throw const FormatException('AniBT 返回的内容不是种子文件');
    }

    final directory = Directory(p.join(downloadDirectory, 'AniBT'));
    await directory.create(recursive: true);
    final staging = await directory.createTemp('.torrent-');
    final temporary = File(p.join(staging.path, 'payload'));
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      return await temporary.rename(
        p.join(directory.path, '$releaseId.torrent'),
      );
    } finally {
      if (await temporary.exists()) await temporary.delete();
      await staging.delete();
    }
  }

  Future<List<AniBtRelease>> find(int subjectId) async {
    final endpoint = Uri.https(_host, '/api/anime/groups', {
      'bgmId': subjectId.toString(),
    });
    final response = await _dio.getUri<Object?>(
      endpoint,
      options: Options(
        validateStatus: (status) => status == 200 || status == 404,
      ),
    );
    if (response.statusCode == 404) return const [];
    final body = response.data;
    final data = body is Map && body['ok'] == true ? body['data'] : null;
    if (data is! Map ||
        data['bgmId'].toString() != '$subjectId' ||
        data['groups'] is! List) {
      throw const FormatException('AniBT 返回的作品资料无法确认');
    }

    final unique = <String, AniBtRelease>{};
    for (final group in (data['groups'] as List).whereType<Map>()) {
      final items = group['items'];
      if (items is! List) continue;
      for (final item in items.whereType<Map>()) {
        final id = _text(item['releaseId']);
        final title = _text(item['title']);
        if (id == null || !_releaseId.hasMatch(id) || title == null) continue;
        final magnet = _magnetUri(item['magnet']);
        final torrent =
            _text(item['torrentStorageId']) == null
                ? null
                : Uri.https(_host, '/api/torrent/$id.torrent');
        if (magnet == null && torrent == null) continue;
        final language = item['language'];
        unique.putIfAbsent(
          id,
          () => AniBtRelease(
            id: id,
            title: title,
            group: _text(group['name']),
            resolution: _text(item['resolution']),
            publishedAt:
                item['publishedAt'] is int ? item['publishedAt'] as int : 0,
            episode: _text(item['episodeKey']),
            size: item['size'] is int ? item['size'] as int : null,
            format: _text(item['format']),
            languages:
                language is List
                    ? language.whereType<String>().toList()
                    : const [],
            magnet: magnet,
            torrent: torrent,
          ),
        );
      }
    }
    return unique.values.toList()..sort((a, b) {
      final byResolution = b._height.compareTo(a._height);
      if (byResolution != 0) return byResolution;
      final byDate = b.publishedAt.compareTo(a.publishedAt);
      return byDate != 0 ? byDate : a.id.compareTo(b.id);
    });
  }

  static String? _text(Object? raw) =>
      raw is String && raw.trim().isNotEmpty ? raw.trim() : null;

  static Uri? _magnetUri(Object? raw) {
    final text = _text(raw);
    final uri = text == null ? null : Uri.tryParse(text);
    if (uri == null ||
        !uri.isScheme('magnet') ||
        uri.hasAuthority ||
        uri.path.isNotEmpty ||
        uri.hasFragment) {
      return null;
    }
    final topics = uri.queryParametersAll['xt'];
    return topics?.any(_infoHash.hasMatch) == true ? uri : null;
  }
}
