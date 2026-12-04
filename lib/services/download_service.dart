import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'm3u8/m3u8_downloader.dart';
import 'portable_profile.dart';

/// 下载任务状态。
enum DownloadStatus {
  queued,
  resolving,
  downloading,
  merging,
  paused,
  completed,
  missing,
  failed,
}

extension DownloadStatusX on DownloadStatus {
  String get label => switch (this) {
    DownloadStatus.queued => '排队中',
    DownloadStatus.resolving => '解析中',
    DownloadStatus.downloading => '下载中',
    DownloadStatus.merging => '合并中',
    DownloadStatus.paused => '已暂停',
    DownloadStatus.completed => '已完成',
    DownloadStatus.missing => '文件缺失',
    DownloadStatus.failed => '失败',
  };

  bool get isActive =>
      this == DownloadStatus.resolving ||
      this == DownloadStatus.downloading ||
      this == DownloadStatus.merging ||
      this == DownloadStatus.queued;
}

/// 单个下载任务（可持久化到 SharedPreferences，重启后恢复）。
class DownloadTask {
  final String id;
  final String title;
  final String url;
  final String? videoId;
  final String? cover;
  final String? videoTitle;
  final String? episodeTitle;
  final int? episodeIndex;
  final String savePath;
  final DownloadStatus status;
  final double progress;
  final int bytesPerSecond;
  final String? error;
  final DateTime createdAt;

  const DownloadTask({
    required this.id,
    required this.title,
    required this.url,
    required this.savePath,
    this.videoId,
    this.cover,
    this.videoTitle,
    this.episodeTitle,
    this.episodeIndex,
    this.status = DownloadStatus.queued,
    this.progress = 0,
    this.bytesPerSecond = 0,
    this.error,
    required this.createdAt,
  });

  DownloadTask copyWith({
    String? savePath,
    DownloadStatus? status,
    double? progress,
    int? bytesPerSecond,
    String? error,
    bool clearError = false,
  }) {
    return DownloadTask(
      id: id,
      title: title,
      url: url,
      videoId: videoId,
      cover: cover,
      videoTitle: videoTitle,
      episodeTitle: episodeTitle,
      episodeIndex: episodeIndex,
      savePath: savePath ?? this.savePath,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      error: clearError ? null : (error ?? this.error),
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'videoId': videoId,
    'cover': cover,
    if (videoTitle != null) 'videoTitle': videoTitle,
    if (episodeTitle != null) 'episodeTitle': episodeTitle,
    if (episodeIndex != null) 'episodeIndex': episodeIndex,
    'savePath': savePath,
    'status': status.name,
    'progress': progress,
    'error': error,
    'createdAt': createdAt.toIso8601String(),
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    return DownloadTask(
      id: json['id'] as String,
      title: json['title'] as String? ?? '未命名',
      url: json['url'] as String? ?? '',
      videoId: json['videoId'] as String?,
      cover: json['cover'] as String?,
      videoTitle: json['videoTitle'] as String?,
      episodeTitle: json['episodeTitle'] as String?,
      episodeIndex: json['episodeIndex'] as int?,
      savePath: json['savePath'] as String? ?? '',
      status: DownloadStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => DownloadStatus.paused,
      ),
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      error: json['error'] as String?,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class DownloadSettings {
  const DownloadSettings({
    this.directory,
    this.concurrentTasks = 2,
    this.limitBytesPerSecond = 0,
  });

  final String? directory;
  final int concurrentTasks;
  final int limitBytesPerSecond;

  factory DownloadSettings.fromJson(Map<String, dynamic> json) {
    final path = json['directory'];
    return DownloadSettings(
      directory:
          path is String && p.isAbsolute(path) ? p.normalize(path) : null,
      concurrentTasks: ((json['concurrentTasks'] as num?)?.toInt() ?? 2).clamp(
        1,
        8,
      ),
      limitBytesPerSecond: ((json['limitBytesPerSecond'] as num?)?.toInt() ?? 0)
          .clamp(0, 100 * 1024 * 1024),
    );
  }

  Map<String, dynamic> toJson() => {
    'directory': directory,
    'concurrentTasks': concurrentTasks,
    'limitBytesPerSecond': limitBytesPerSecond,
  };
}

/// 下载服务：管理 HLS 与媒体直链的离线文件。
///
/// - 暂停后再次开始会复用 `.segments/` 已完成分片（断点续传）；
/// - 任务列表持久化，应用重启后恢复（进行中的任务标记为暂停）。
class DownloadService {
  DownloadService({
    M3u8Downloader? downloader,
    Future<Directory> Function()? baseDirectory,
    Directory? portableDownloads,
  }) : _downloader = downloader ?? M3u8Downloader(),
       _baseDirectory = baseDirectory ?? getApplicationDocumentsDirectory,
       _portableDownloads = portableDownloads;

  static const String _storageKey = 'downloads_v1';
  static const String _settingsKey = 'download_settings_v1';

  final M3u8Downloader _downloader;
  final Future<Directory> Function() _baseDirectory;
  final Directory? _portableDownloads;

  final List<DownloadTask> _tasks = [];
  final List<String> _queue = [];
  final Map<String, ({CancelToken token, Completer<void> finished})> _runs = {};
  final Set<String> _deleting = {};
  final StreamController<List<DownloadTask>> _controller =
      StreamController<List<DownloadTask>>.broadcast();
  Future<void>? _initialization;
  bool _disposed = false;
  DownloadSettings _settings = const DownloadSettings();
  DownloadSettings get settings => _settings;

  Stream<List<DownloadTask>> get taskStream => _controller.stream;
  List<DownloadTask> get tasks => List.unmodifiable(_tasks);

  Future<void> init() => _initialization ??= _load();

  Future<String> effectiveDirectory() async {
    await init();
    return _settings.directory ?? (await _defaultDownloadsDirectory()).path;
  }

  Future<void> saveSettings(DownloadSettings settings) async {
    await init();
    final path = settings.directory?.trim();
    if (path != null && !p.isAbsolute(path)) {
      throw const FormatException('请输入绝对目录路径，例如 D:\\Banmaku\\Downloads');
    }
    final updated = DownloadSettings.fromJson({
      ...settings.toJson(),
      'directory': path,
    });
    if (updated.directory case final String directory) {
      await Directory(directory).create(recursive: true);
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_settingsKey, jsonEncode(updated.toJson()))) {
      throw StateError('保存下载设置失败');
    }
    _settings = updated;
    _downloader.limitBytesPerSecond = updated.limitBytesPerSecond;
    _pump();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final settings = prefs.getString(_settingsKey);
      if (settings != null) {
        try {
          _settings = DownloadSettings.fromJson(
            jsonDecode(settings) as Map<String, dynamic>,
          );
          _downloader.limitBytesPerSecond = _settings.limitBytesPerSecond;
        } catch (error) {
          debugPrint('恢复下载设置失败: $error');
        }
      }
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List;
        for (final item in list) {
          if (item is! Map<String, dynamic>) continue;
          var task = DownloadTask.fromJson(item);
          final portable = _portableDownloads;
          if (portable != null) {
            if (p.isAbsolute(task.savePath)) {
              if (item['externalPath'] != true ||
                  !isPortableDownloadName(p.basename(task.savePath))) {
                continue;
              }
            } else {
              if (!isPortableDownloadName(task.savePath)) continue;
              task = task.copyWith(
                savePath: p.join(portable.path, task.savePath),
              );
            }
          }
          // 上次退出时仍在进行中的任务：重启后标记为暂停，等待用户继续。
          if (task.status.isActive) {
            task = task.copyWith(status: DownloadStatus.paused);
          }
          _tasks.add(task);
        }
        _tasks.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _refreshLocalFiles();
        _emit();
      }
    } catch (e) {
      debugPrint('DownloadService init failed: $e');
    }
  }

  /// 加入下载队列，立即返回任务对象（后台继续下载）。
  Future<DownloadTask> addTask({
    required String title,
    required String url,
    String? videoId,
    String? cover,
    String? videoTitle,
    String? episodeTitle,
    int? episodeIndex,
  }) async {
    await init();
    final dir = await _downloadsDirectory();
    final id = const Uuid().v4();
    final savePath = p.join(dir.path, '${_safeFileName(title)}-$id.ts');
    final task = DownloadTask(
      id: id,
      title: title,
      url: url,
      videoId: videoId,
      cover: cover,
      videoTitle: videoTitle,
      episodeTitle: episodeTitle,
      episodeIndex: episodeIndex,
      savePath: savePath,
      createdAt: DateTime.now(),
    );
    _tasks.insert(0, task);
    _queue.add(id);
    _emit();
    unawaited(_persist());
    _pump();
    return task;
  }

  void pauseTask(String id) {
    final task = _find(id);
    if (task == null || !task.status.isActive || _deleting.contains(id)) return;
    _queue.remove(id);
    _runs[id]?.token.cancel();
    _replace(task.copyWith(status: DownloadStatus.paused, bytesPerSecond: 0));
    _emit();
    unawaited(_persist());
  }

  void resumeTask(String id) {
    final task = _find(id);
    if (task == null || _deleting.contains(id)) return;
    if (task.status != DownloadStatus.paused &&
        task.status != DownloadStatus.failed &&
        task.status != DownloadStatus.missing) {
      return;
    }
    _replace(task.copyWith(status: DownloadStatus.queued, clearError: true));
    if (!_queue.contains(id)) _queue.add(id);
    _emit();
    unawaited(_persist());
    _pump();
  }

  Future<void> removeTask(String id) async {
    final task = _find(id);
    if (task == null || !_deleting.add(id)) return;
    _queue.remove(id);
    final run = _runs[id];
    run?.token.cancel();
    try {
      if (run != null) await run.finished.future;
      await _deletePartials(_find(id) ?? task);
      _tasks.removeWhere((t) => t.id == id);
    } on FileSystemException {
      final current = _find(id) ?? task;
      _replace(
        current.copyWith(
          status:
              current.status.isActive ? DownloadStatus.paused : current.status,
          bytesPerSecond: 0,
          error: '无法删除文件，请检查文件占用和目录权限后重试',
        ),
      );
      _refreshLocalFiles();
    } finally {
      _deleting.remove(id);
      _emit();
      await _persist();
    }
  }

  Future<void> clearCompleted() async {
    final completed =
        _tasks
            .where((t) => t.status == DownloadStatus.completed)
            .map((t) => t.id)
            .toList();
    for (final id in completed) {
      await removeTask(id);
    }
  }

  void refreshLocalFiles() {
    if (_refreshLocalFiles()) {
      _emit();
      unawaited(_persist());
    }
  }

  bool _refreshLocalFiles() {
    var changed = false;
    for (var index = 0; index < _tasks.length; index++) {
      final task = _tasks[index];
      final status = task.status;
      if (status != DownloadStatus.completed &&
          status != DownloadStatus.missing) {
        continue;
      }
      final exists =
          task.savePath.isNotEmpty && File(task.savePath).existsSync();
      if (exists != (status == DownloadStatus.completed)) {
        _tasks[index] = task.copyWith(
          status: exists ? DownloadStatus.completed : DownloadStatus.missing,
          progress: exists ? 1 : 0,
        );
        changed = true;
      }
    }
    return changed;
  }

  void _pump() {
    while (!_disposed && _runs.length < _settings.concurrentTasks) {
      final index = _queue.indexWhere((id) => !_runs.containsKey(id));
      if (index < 0) return;
      final id = _queue.removeAt(index);
      final task = _find(id);
      if (task == null) continue;
      final run = (token: CancelToken(), finished: Completer<void>());
      _runs[id] = run;
      unawaited(
        _run(task, run.token).whenComplete(() {
          _runs.remove(id);
          run.finished.complete();
          _pump();
        }),
      );
    }
  }

  Future<void> _run(DownloadTask task, CancelToken token) async {
    _replace(task.copyWith(status: DownloadStatus.resolving, progress: 0));
    _emit();
    var received = 0;
    var previousBytes = 0;
    final elapsed = Stopwatch()..start();
    var previousTime = 0;
    final rateTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final current = _find(task.id);
      if (token.isCancelled || current?.status != DownloadStatus.downloading) {
        return;
      }
      final now = elapsed.elapsedMicroseconds;
      final speed =
          ((received - previousBytes) * 1000000 / (now - previousTime)).round();
      previousBytes = received;
      previousTime = now;
      if (speed != current!.bytesPerSecond) {
        _replace(current.copyWith(bytesPerSecond: speed));
        _emit();
      }
    });

    try {
      final result = await _downloader.download(
        url: task.url,
        savePath: task.savePath,
        cancelToken: token,
        onProgress: (progress) {
          if (token.isCancelled) return;
          received = progress.receivedBytes;
          final current = _find(task.id) ?? task;
          final phase = switch (progress.phase) {
            M3u8DownloadPhase.resolving => DownloadStatus.resolving,
            M3u8DownloadPhase.downloading ||
            M3u8DownloadPhase.done => DownloadStatus.downloading,
            M3u8DownloadPhase.merging => DownloadStatus.merging,
          };
          if (phase == current.status &&
              (progress.fraction - current.progress).abs() < .005) {
            return;
          }
          _replace(
            current.copyWith(
              status: phase,
              progress: progress.fraction,
              bytesPerSecond:
                  phase == DownloadStatus.downloading
                      ? current.bytesPerSecond
                      : 0,
            ),
          );
          _emit();
        },
      );
      // A committed output wins a concurrent pause. Removal waits for this
      // path to be recorded before cleaning it up.
      _queue.remove(task.id);
      _replace(
        task.copyWith(
          status: DownloadStatus.completed,
          progress: 1,
          bytesPerSecond: 0,
          savePath: result.filePath,
        ),
      );
    } catch (e) {
      if (token.isCancelled) return;
      final cancelled = e is DioException && CancelToken.isCancel(e);
      final current = _find(task.id) ?? task;
      _replace(
        current.copyWith(
          status: cancelled ? DownloadStatus.paused : DownloadStatus.failed,
          bytesPerSecond: 0,
          error: cancelled ? null : e.toString(),
          clearError: cancelled,
        ),
      );
    } finally {
      rateTimer.cancel();
      _emit();
      await _persist();
    }
  }

  Future<Directory> _downloadsDirectory() async {
    return Directory(await effectiveDirectory()).create(recursive: true);
  }

  Future<Directory> _defaultDownloadsDirectory() async =>
      _portableDownloads ??
      Directory(p.join((await _baseDirectory()).path, 'Banmaku', 'Downloads'));

  Future<void> _deletePartials(DownloadTask task) async {
    if (!p.isAbsolute(task.savePath)) return;
    for (final path in [task.savePath, '${task.savePath}.part']) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    final segments = Directory('${task.savePath}.segments');
    if (await segments.exists()) await segments.delete(recursive: true);
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey,
        jsonEncode(
          _tasks.map((task) {
            final json = task.toJson();
            final portable = _portableDownloads;
            if (portable != null) {
              if (p.equals(p.dirname(task.savePath), portable.path)) {
                json['savePath'] = p.basename(task.savePath);
              } else {
                json['externalPath'] = true;
              }
            }
            return json;
          }).toList(),
        ),
      );
    } catch (e) {
      debugPrint('保存下载任务失败: $e');
    }
  }

  void _replace(DownloadTask task) {
    final index = _tasks.indexWhere((t) => t.id == task.id);
    if (index >= 0) {
      _tasks[index] = task;
    }
  }

  DownloadTask? _find(String id) {
    for (final task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(List.unmodifiable(_tasks));
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final run in _runs.values) {
      run.token.cancel();
    }
    _controller.close();
  }

  static String _safeFileName(String title) {
    final cleaned =
        title
            .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    if (cleaned.isEmpty) return 'video';
    return cleaned.length > 80 ? cleaned.substring(0, 80) : cleaned;
  }
}
