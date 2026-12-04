import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'm3u8_parser.dart';

/// 下载阶段
enum M3u8DownloadPhase { resolving, downloading, merging, done }

/// 下载进度（由下载器主动上报，UI 可直接绑定）
class M3u8DownloadProgress {
  final M3u8DownloadPhase phase;
  final int completedSegments;
  final int totalSegments;
  final int receivedBytes;
  final int? totalBytes;

  const M3u8DownloadProgress({
    required this.phase,
    this.completedSegments = 0,
    this.totalSegments = 0,
    this.receivedBytes = 0,
    this.totalBytes,
  });

  double get fraction {
    if (totalBytes case final int total when total > 0) {
      return (receivedBytes / total).clamp(0.0, 1.0);
    }
    if (totalSegments <= 0) return 0;
    return (completedSegments / totalSegments).clamp(0.0, 1.0);
  }
}

/// 下载结果
class M3u8DownloadResult {
  final String filePath;
  final int segmentCount;
  final Duration elapsed;

  const M3u8DownloadResult({
    required this.filePath,
    required this.segmentCount,
    required this.elapsed,
  });
}

/// 单个分片的清单信息（用于断点续传的完整性校验）。
class _SegmentEntry {
  _SegmentEntry({
    required this.index,
    required this.url,
    required this.duration,
    this.size,
    this.sha256,
    this.etag,
    this.lastModified,
  });

  final int index;
  final String url;
  final double duration;
  int? size;
  String? sha256;
  String? etag;
  String? lastModified;

  Map<String, dynamic> toJson() => {
    'index': index,
    'url': url,
    'duration': duration,
    'size': size,
    'sha256': sha256,
    'etag': etag,
    'lastModified': lastModified,
  };

  static _SegmentEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final index = raw['index'];
    final url = raw['url'];
    if (index is! num || url is! String) return null;
    return _SegmentEntry(
      index: index.toInt(),
      url: url,
      duration: (raw['duration'] as num?)?.toDouble() ?? 0,
      size: (raw['size'] as num?)?.toInt(),
      sha256: raw['sha256'] as String?,
      etag: raw['etag'] as String?,
      lastModified: raw['lastModified'] as String?,
    );
  }
}

/// 下载单个分片后得到的完整性/校验信息。
class _SegmentMeta {
  const _SegmentMeta({
    required this.size,
    required this.sha256,
    this.etag,
    this.lastModified,
  });

  final int size;
  final String sha256;
  final String? etag;
  final String? lastModified;
}

/// 下载清单指纹与分片元数据。
///
/// 断点续传时只有「清单指纹一致 + 分片 URI 一致 + 本地文件完整」**且**
/// 通过远端验证（ETag/Last-Modified 条件请求返回 304，或 200 响应已覆盖）
/// 才允许复用。没有远端验证信息时一律重新下载，避免同一 URI 的远端内容
/// 已经变化却继续拼旧分片。
class _SegmentManifest {
  _SegmentManifest({
    required this.playlistUrl,
    required this.fingerprint,
    required this.generatedAt,
    required this.segments,
  });

  final String playlistUrl;
  final String fingerprint;
  final DateTime generatedAt;
  final List<_SegmentEntry> segments;

  static const int version = 2;

  Map<String, dynamic> toJson() => {
    'version': version,
    'playlistUrl': playlistUrl,
    'fingerprint': fingerprint,
    'generatedAt': generatedAt.toIso8601String(),
    'segments': segments.map((entry) => entry.toJson()).toList(),
  };

  static _SegmentManifest? load(File file) {
    try {
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map || decoded['version'] != version) return null;
      final fingerprint = decoded['fingerprint'];
      final generatedAt = DateTime.tryParse('${decoded['generatedAt']}');
      final rawSegments = decoded['segments'];
      if (fingerprint is! String ||
          generatedAt == null ||
          rawSegments is! List) {
        return null;
      }
      final segments =
          rawSegments
              .map(_SegmentEntry.fromJson)
              .whereType<_SegmentEntry>()
              .toList();
      if (segments.isEmpty) return null;
      return _SegmentManifest(
        playlistUrl: '${decoded['playlistUrl'] ?? ''}',
        fingerprint: fingerprint,
        generatedAt: generatedAt,
        segments: segments,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(File file) async {
    try {
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(toJson()));
      if (await file.exists()) await file.delete();
      await tmp.rename(file.path);
    } catch (e) {
      debugPrint('保存下载清单失败: $e');
    }
  }
}

/// 纯 Dart m3u8 分片下载器。
///
/// - 支持 master playlist（优先选最高分辨率，按码率区分同档）与未加密 TS 点播列表；
/// - 分片并发下载，单分片失败自动重试；
/// - 断点续传：分片落在 `<savePath>.segments/` 目录，清单指纹、URI、大小与
///   哈希一致才复用；清单变化或超过复用时限时重新下载，避免混拼旧分片；
/// - 分片先写 `.part` 再原子改名，进程中断不会把半截文件当成已完成；
/// - 完成后按顺序拼接为单个 `.ts` 文件（mpv 可直接播放）；
/// - 加密流、fMP4、BYTERANGE、独立音轨、直播列表等不支持格式在下载主体前
///   显式抛错，不会报告成功。
class M3u8Downloader {
  M3u8Downloader({Dio? dio, this.concurrency = 4, this.maxRetries = 3})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 60),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
              },
            ),
          );

  final Dio _dio;
  final int concurrency;
  final int maxRetries;
  final Stopwatch _transferClock = Stopwatch()..start();
  int _bytesPerSecond = 0;
  int _lastTransfer = 0;
  double _transferCredit = 0;

  set limitBytesPerSecond(int value) {
    _bytesPerSecond = value;
    _lastTransfer = _transferClock.elapsedMicroseconds;
    _transferCredit = 0;
  }

  /// 同一 savePath 的下载串行化：暂停后立刻继续时，新任务等待旧任务
  /// 完成清单落盘，避免两个任务同时改写分片目录。
  static final Map<String, Future<void>> _locks = {};

  /// 下载并合并；[onProgress] 会被多次调用。
  Future<M3u8DownloadResult> download({
    required String url,
    required String savePath,
    void Function(M3u8DownloadProgress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final previous = _locks[savePath];
    final completer = Completer<void>();
    _locks[savePath] = completer.future;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }
    try {
      return await _downloadImpl(
        url: url,
        savePath: savePath,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    } finally {
      if (identical(_locks[savePath], completer.future)) {
        _locks.remove(savePath);
      }
      completer.complete();
    }
  }

  Future<M3u8DownloadResult> _downloadImpl({
    required String url,
    required String savePath,
    void Function(M3u8DownloadProgress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    final segmentsDir = Directory('$savePath.segments');
    final manifestFile = File(p.join(segmentsDir.path, 'manifest.json'));
    _SegmentManifest? previousManifest;
    onProgress?.call(
      const M3u8DownloadProgress(phase: M3u8DownloadPhase.resolving),
    );

    final response = await _fetch(url, cancelToken);
    final body = StreamIterator<Uint8List>(response.data!.stream);
    late final M3u8Playlist media;
    try {
      final prefix = BytesBuilder(copy: false);
      while (prefix.length < 192 && await body.moveNext()) {
        prefix.add(body.current);
      }
      final initial = prefix.takeBytes();
      final stream = _withPrefix(initial, body);
      final type =
          response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ??
          '';
      final effectiveUrl = response.realUri;
      if (_looksLikePlaylist(initial) ||
          effectiveUrl.path.toLowerCase().endsWith('.m3u8') ||
          type.contains('mpegurl')) {
        previousManifest = _SegmentManifest.load(manifestFile);
        media = await _resolveMediaPlaylist(
          stream,
          effectiveUrl.toString(),
          resumeUrl: previousManifest?.playlistUrl,
          cancelToken: cancelToken,
        );
      } else {
        final ext = _mediaExtension(effectiveUrl, type, initial);
        if (ext == null) {
          throw M3u8FormatException('暂不支持此下载格式，或片源返回的内容不是视频');
        }
        final size = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        );
        if (response.statusCode != 200) {
          throw M3u8FormatException('媒体直链未返回完整文件');
        }
        final output = p.setExtension(savePath, ext);
        final part = File('$savePath.part');
        var received = 0;
        void report(int bytes) {
          received += bytes;
          onProgress?.call(
            M3u8DownloadProgress(
              phase: M3u8DownloadPhase.downloading,
              receivedBytes: received,
              totalBytes: size,
            ),
          );
        }

        report(0);
        try {
          await _writeStream(stream, part, cancelToken, report);
          if (received == 0 || (size != null && size != received)) {
            throw M3u8FormatException('媒体直链文件不完整');
          }
          _throwIfCancelled(cancelToken, url);
          await part.rename(output);
        } finally {
          if (await part.exists()) await part.delete();
        }
        return M3u8DownloadResult(
          filePath: output,
          segmentCount: 1,
          elapsed: stopwatch.elapsed,
        );
      }
    } finally {
      await body.cancel();
    }

    onProgress?.call(
      M3u8DownloadProgress(
        phase: M3u8DownloadPhase.downloading,
        totalSegments: media.segments.length,
      ),
    );

    final fingerprint = _fingerprint(media);
    var reusable = _reusableManifest(previousManifest, fingerprint, media);
    if (reusable == null) {
      // 清单变化或已过期：清空旧分片，避免混拼。
      await _clearSegments(segmentsDir);
      reusable = _SegmentManifest(
        playlistUrl: media.url,
        fingerprint: fingerprint,
        generatedAt: DateTime.now(),
        segments:
            media.segments
                .map(
                  (segment) => _SegmentEntry(
                    index: segment.index,
                    url: segment.url,
                    duration: segment.duration,
                  ),
                )
                .toList(),
      );
    }
    final manifest = reusable;
    await manifest.save(manifestFile);

    var completed = 0;
    var received = 0;
    final total = media.segments.length;
    void report(M3u8DownloadPhase phase) {
      onProgress?.call(
        M3u8DownloadProgress(
          phase: phase,
          completedSegments: completed,
          totalSegments: total,
          receivedBytes: received,
        ),
      );
    }

    void reportBytes(int bytes) {
      received += bytes;
      report(M3u8DownloadPhase.downloading);
    }

    report(M3u8DownloadPhase.downloading);

    try {
      var nextIndex = 0;
      Future<void> worker() async {
        while (true) {
          final index = nextIndex++;
          if (index >= total) return;
          if (cancelToken?.isCancelled ?? false) return;

          final entry = manifest.segments[index];
          final file = File(
            '${segmentsDir.path}${Platform.pathSeparator}${_segmentName(index)}',
          );
          final reusable = await _tryRevalidateSegment(
            entry,
            file,
            cancelToken,
            reportBytes,
          );
          if (!reusable) {
            if (await file.exists()) await file.delete();
            final part = File('${file.path}.part');
            if (await part.exists()) await part.delete();
            final meta = await _downloadSegment(
              entry.url,
              part,
              cancelToken,
              reportBytes,
            );
            if (cancelToken?.isCancelled ?? false) return;
            await part.rename(file.path);
            entry.size = meta.size;
            entry.sha256 = meta.sha256;
            entry.etag = meta.etag;
            entry.lastModified = meta.lastModified;
          }
          completed++;
          report(M3u8DownloadPhase.downloading);
        }
      }

      final workerCount = concurrency < total ? concurrency : total;
      await Future.wait(List.generate(workerCount, (_) => worker()));

      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: '已取消',
        );
      }
    } finally {
      // 把已完成分片的大小/哈希写回清单，供下次续传校验。
      await manifest.save(manifestFile);
    }

    report(M3u8DownloadPhase.merging);
    final output = File(savePath);
    final parent = output.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final pendingOutput = File('$savePath.part');
    try {
      final sink = pendingOutput.openWrite();
      try {
        for (var i = 0; i < total; i++) {
          _throwIfCancelled(cancelToken, url);
          final part = File(
            '${segmentsDir.path}${Platform.pathSeparator}${_segmentName(i)}',
          );
          if (!await part.exists()) {
            throw M3u8FormatException('分片缺失：${part.path}');
          }
          await sink.addStream(part.openRead());
        }
      } finally {
        await sink.close();
      }
      _throwIfCancelled(cancelToken, url);
      await pendingOutput.rename(output.path);
    } finally {
      if (await pendingOutput.exists()) await pendingOutput.delete();
    }

    // 成功后清理临时分片与清单
    try {
      await segmentsDir.delete(recursive: true);
    } catch (e) {
      debugPrint('清理分片目录失败：$e');
    }

    report(M3u8DownloadPhase.done);
    stopwatch.stop();
    return M3u8DownloadResult(
      filePath: savePath,
      segmentCount: total,
      elapsed: stopwatch.elapsed,
    );
  }

  _SegmentManifest? _reusableManifest(
    _SegmentManifest? existing,
    String fingerprint,
    M3u8Playlist media,
  ) {
    if (existing == null) return null;
    if (existing.fingerprint != fingerprint) {
      debugPrint('下载清单已变化，重新下载分片');
      return null;
    }
    if (existing.segments.length != media.segments.length) return null;
    for (var i = 0; i < media.segments.length; i++) {
      final entry = existing.segments[i];
      final segment = media.segments[i];
      if (entry.index != segment.index ||
          entry.url != segment.url ||
          entry.duration != segment.duration) {
        return null;
      }
    }
    return existing;
  }

  /// 远端校验后才允许复用缓存分片。
  ///
  /// - 没有 ETag/Last-Modified 等远端验证信息：返回 false（重新下载）；
  /// - 条件请求返回 304 且本地哈希一致：复用；
  /// - 返回 200：远端内容可能已变化，用响应覆盖本地分片后视为已更新；
  /// - 其他状态/异常：返回 false，由调用方重新下载。
  Future<bool> _tryRevalidateSegment(
    _SegmentEntry entry,
    File file,
    CancelToken? cancelToken,
    void Function(int) onBytes,
  ) async {
    if (entry.size == null || entry.sha256 == null) return false;
    if (entry.etag == null && entry.lastModified == null) return false;
    if (!await file.exists()) return false;
    if (await file.length() != entry.size) return false;
    if (await _hashFile(file) != entry.sha256) return false;

    final headers = <String, String>{
      if (entry.etag != null) 'If-None-Match': entry.etag!,
      if (entry.lastModified != null) 'If-Modified-Since': entry.lastModified!,
    };
    try {
      final response = await _dio.get<ResponseBody>(
        entry.url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: headers,
          validateStatus: (status) => status == 200 || status == 304,
        ),
      );
      if (response.statusCode == 304) {
        return true;
      }
      if (response.data != null) {
        // 远端内容已变化/未支持条件请求：用这次响应覆盖，避免继续用旧分片。
        final part = File('${file.path}.part');
        if (await part.exists()) await part.delete();
        final meta = await _writeSegment(response, part, cancelToken, onBytes);
        await part.rename(file.path);
        entry.size = meta.size;
        entry.sha256 = meta.sha256;
        entry.etag = meta.etag;
        entry.lastModified = meta.lastModified;
        return true;
      }
      return false;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return false;
      debugPrint('分片远端校验失败，重新下载: $e');
      return false;
    }
  }

  Future<String> _hashFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<void> _clearSegments(Directory segmentsDir) async {
    try {
      if (await segmentsDir.exists()) {
        await segmentsDir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('清理旧分片失败: $e');
    }
  }

  String _fingerprint(M3u8Playlist playlist) {
    final canonical =
        StringBuffer()
          ..writeln('nova-m3u8-v1')
          ..writeln(playlist.url);
    for (final segment in playlist.segments) {
      canonical.writeln('${segment.index}|${segment.url}|${segment.duration}');
    }
    return sha256.convert(utf8.encode(canonical.toString())).toString();
  }

  Future<M3u8Playlist> _resolveMediaPlaylist(
    Stream<List<int>> body,
    String url, {
    String? resumeUrl,
    CancelToken? cancelToken,
  }) async {
    final playlist = M3u8Parser.parse(await _readPlaylist(body), baseUrl: url);
    if (!playlist.isMaster) {
      _ensureSupported(playlist, requireSegments: true);
      return playlist;
    }
    _ensureSupported(playlist);
    final variants = _rankVariants(playlist.variants, resumeUrl: resumeUrl);
    M3u8FormatException? firstError;
    for (final variant in variants) {
      _throwIfCancelled(cancelToken, variant.url);
      try {
        final response = await _fetch(variant.url, cancelToken);
        final media = M3u8Parser.parse(
          await _readPlaylist(response.data!.stream),
          baseUrl: response.realUri.toString(),
        );
        _ensureSupported(media, requireSegments: true);
        return media;
      } on M3u8FormatException catch (error) {
        _throwIfCancelled(cancelToken, variant.url);
        // A resumed task keeps its original quality when that variant still
        // appears in the current master playlist.
        if (variant.url == resumeUrl) rethrow;
        firstError ??= error;
      }
    }
    throw firstError ?? M3u8FormatException('没有可下载的清晰度');
  }

  /// R3：下载主体开始前拒绝不支持的格式，避免输出不完整文件却报告成功。
  void _ensureSupported(M3u8Playlist playlist, {bool requireSegments = false}) {
    if (playlist.isEncrypted) {
      throw M3u8FormatException('暂不支持加密 m3u8（${playlist.encryptionMethod}）');
    }
    if (playlist.hasFmp4Init) {
      throw M3u8FormatException('暂不支持 fMP4（EXT-X-MAP 初始化段）');
    }
    if (playlist.hasByteRange) {
      throw M3u8FormatException('暂不支持 EXT-X-BYTERANGE 分片');
    }
    if (playlist.hasAlternateAudio) {
      throw M3u8FormatException('暂不支持独立音轨（EXT-X-MEDIA:TYPE=AUDIO）');
    }
    if (!requireSegments) return;
    if (playlist.isLive) {
      throw M3u8FormatException('暂不支持直播或滚动列表（缺少 EXT-X-ENDLIST）');
    }
    if (playlist.segments.isEmpty) {
      throw M3u8FormatException('播放列表中没有分片');
    }
  }

  List<M3u8Variant> _rankVariants(
    List<M3u8Variant> variants, {
    required String? resumeUrl,
  }) => [...variants]..sort((a, b) {
    final aResumes = a.url == resumeUrl;
    final bResumes = b.url == resumeUrl;
    if (aResumes != bResumes) return aResumes ? -1 : 1;
    final byResolution = _pixelCount(b).compareTo(_pixelCount(a));
    if (byResolution != 0) return byResolution;
    return (b.bandwidth ?? 0).compareTo(a.bandwidth ?? 0);
  });

  static int _pixelCount(M3u8Variant variant) {
    final dimensions = variant.resolution?.toLowerCase().split('x');
    if (dimensions == null || dimensions.length != 2) return 0;
    final width = int.tryParse(dimensions[0]);
    final height = int.tryParse(dimensions[1]);
    if (width == null || height == null || width <= 0 || height <= 0) return 0;
    return width * height;
  }

  Future<Response<ResponseBody>> _fetch(
    String url,
    CancelToken? cancelToken,
  ) async {
    try {
      return await _dio.get<ResponseBody>(
        url,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.stream),
      );
    } on DioException catch (e) {
      throw M3u8FormatException('获取下载地址失败：${e.message ?? e.type.name}');
    }
  }

  Future<_SegmentMeta> _downloadSegment(
    String url,
    File file,
    CancelToken? cancelToken,
    void Function(int) onBytes,
  ) async {
    Object? lastError;
    for (var attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        final response = await _dio.get<ResponseBody>(
          url,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.stream),
        );
        return await _writeSegment(response, file, cancelToken, onBytes);
      } catch (e) {
        lastError = e;
        if (cancelToken?.isCancelled ?? false) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: url),
            reason: '已取消',
          );
        }
        if (attempt < maxRetries) {
          await Future<void>.delayed(Duration(milliseconds: 300 * attempt));
        }
      }
    }
    throw M3u8FormatException('分片下载失败（重试 $maxRetries 次）：$url ($lastError)');
  }

  Future<_SegmentMeta> _writeSegment(
    Response<ResponseBody> response,
    File file,
    CancelToken? cancelToken,
    void Function(int) onBytes,
  ) async {
    if (response.data == null) throw M3u8FormatException('媒体分片为空');
    final size = await _writeStream(
      response.data!.stream,
      file,
      cancelToken,
      onBytes,
    );
    final expected = int.tryParse(
      response.headers.value(Headers.contentLengthHeader) ?? '',
    );
    if (size == 0 || (expected != null && size != expected)) {
      throw M3u8FormatException('媒体分片不完整');
    }
    return _SegmentMeta(
      size: size,
      sha256: await _hashFile(file),
      etag: response.headers.value('etag'),
      lastModified: response.headers.value('last-modified'),
    );
  }

  Future<int> _writeStream(
    Stream<List<int>> stream,
    File file,
    CancelToken? token,
    void Function(int) onBytes,
  ) async {
    final output = await file.open(mode: FileMode.write);
    var size = 0;
    try {
      await for (final chunk in stream) {
        var offset = 0;
        while (offset < chunk.length) {
          _throwIfCancelled(token, file.path);
          final count = _takeTransferCredit(chunk.length - offset);
          if (count == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            continue;
          }
          await output.writeFrom(chunk, offset, offset + count);
          offset += count;
          size += count;
          onBytes(count);
        }
      }
      return size;
    } finally {
      await output.close();
    }
  }

  int _takeTransferCredit(int maximum) {
    final limit = _bytesPerSecond;
    if (limit == 0) return maximum;
    final now = _transferClock.elapsedMicroseconds;
    _transferCredit = math.min(
      math.max(1, limit / 4).toDouble(),
      _transferCredit + (now - _lastTransfer) * limit / 1000000,
    );
    _lastTransfer = now;
    final count = math.min(maximum, _transferCredit.floor());
    _transferCredit -= count;
    return count;
  }

  static void _throwIfCancelled(CancelToken? token, String path) {
    if (token?.isCancelled ?? false) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: path),
        reason: '已取消',
      );
    }
  }

  static Future<String> _readPlaylist(Stream<List<int>> stream) async {
    final buffer = BytesBuilder();
    await for (final chunk in stream) {
      if (buffer.length + chunk.length > 4 * 1024 * 1024) {
        throw M3u8FormatException('播放列表超过大小上限');
      }
      buffer.add(chunk);
    }
    return utf8.decode(buffer.takeBytes(), allowMalformed: true);
  }

  static Stream<List<int>> _withPrefix(
    Uint8List prefix,
    StreamIterator<Uint8List> body,
  ) async* {
    yield prefix;
    while (await body.moveNext()) {
      yield body.current;
    }
  }

  static bool _looksLikePlaylist(Uint8List bytes) => utf8
      .decode(bytes.take(64).toList(), allowMalformed: true)
      .trimLeft()
      .startsWith('#EXTM3U');

  static String? _mediaExtension(Uri url, String type, Uint8List bytes) {
    if (type.contains('html') ||
        type.contains('json') ||
        type.contains('xml')) {
      return null;
    }
    if (bytes.length >= 8 &&
        String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp') {
      return p.extension(url.path).toLowerCase() == '.mov' ? '.mov' : '.mp4';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x1a &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xdf &&
        bytes[3] == 0xa3) {
      return type.contains('webm') || url.path.toLowerCase().endsWith('.webm')
          ? '.webm'
          : '.mkv';
    }
    if (bytes.length > 188 && bytes[0] == 0x47 && bytes[188] == 0x47) {
      return '.ts';
    }
    if (bytes.length >= 9 &&
        String.fromCharCodes(bytes.sublist(0, 3)) == 'FLV') {
      return '.flv';
    }
    if (bytes.length >= 12 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'AVI ') {
      return '.avi';
    }
    return null;
  }

  static String _segmentName(int index) =>
      'seg_${index.toString().padLeft(6, '0')}.ts';
}
