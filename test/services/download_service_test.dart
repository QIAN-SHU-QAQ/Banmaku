import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/services/download_service.dart';
import 'package:banmaku/services/m3u8/m3u8_downloader.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.responses);

  final Map<String, List<int>> responses;
  final Map<String, Duration> delays = {};
  final List<String> requests = [];
  final Map<String, String> contentTypes = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    requests.add(url);
    final delay = delays[url];
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    final data = responses[url];
    if (data == null) {
      return ResponseBody.fromString('not found', 404);
    }
    if (options.responseType == ResponseType.plain) {
      return ResponseBody.fromString(
        utf8.decode(data),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.textPlainContentType],
        },
      );
    }
    return ResponseBody.fromBytes(
      data,
      200,
      headers: {
        if (contentTypes[url] case final String contentType)
          Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ControlledDownloader extends M3u8Downloader {
  final calls =
      <({CancelToken token, Completer<M3u8DownloadResult> pending})>[];

  @override
  Future<M3u8DownloadResult> download({
    required String url,
    required String savePath,
    void Function(M3u8DownloadProgress)? onProgress,
    CancelToken? cancelToken,
  }) {
    final pending = Completer<M3u8DownloadResult>();
    calls.add((token: cancelToken!, pending: pending));
    return pending.future;
  }
}

int Function() _holdWindowsFile(String path) {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final create = kernel.lookupFunction<
    IntPtr Function(
      Pointer<Utf16>,
      Uint32,
      Uint32,
      Pointer<Void>,
      Uint32,
      Uint32,
      IntPtr,
    ),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
  >('CreateFileW');
  final close = kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  final wide = path.toNativeUtf16();
  try {
    final handle = create(wide, 0x80000000, 1, nullptr, 3, 0x80, 0);
    expect(handle, isNot(-1));
    return () => close(handle);
  } finally {
    calloc.free(wide);
  }
}

Future<void> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _Adapter adapter;
  late DownloadService service;

  const playlistUrl = 'https://cdn.test/hls/index.m3u8';
  const mediaPlaylist = '''
#EXTM3U
#EXTINF:4,
s0.ts
#EXTINF:4,
s1.ts
#EXT-X-ENDLIST
''';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('nova_download_');
    adapter = _Adapter({
      playlistUrl: utf8.encode(mediaPlaylist),
      'https://cdn.test/hls/s0.ts': [1, 2, 3],
      'https://cdn.test/hls/s1.ts': [4, 5],
    });
    service = DownloadService(
      downloader: M3u8Downloader(
        dio: Dio()..httpClientAdapter = adapter,
        concurrency: 1,
      ),
      baseDirectory: () async => tempDir,
    );
    await service.init();
  });

  tearDown(() {
    service.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('加入任务后完成下载，文件按分片顺序合并', () async {
    final task = await service.addTask(title: '测试番剧/第1集', url: playlistUrl);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );

    final completed = service.tasks.single;
    expect(completed.id, task.id);
    expect(completed.progress, 1);
    expect(completed.savePath, contains('测试番剧_第1集'));
    final file = File(completed.savePath);
    expect(file.existsSync(), isTrue);
    expect(file.readAsBytesSync(), [1, 2, 3, 4, 5]);
  });

  test('便携下载记录可在移动文件夹后恢复', () async {
    final original = Directory(p.join(tempDir.path, 'original'));
    final portable = DownloadService(
      downloader: M3u8Downloader(dio: Dio()..httpClientAdapter = adapter),
      portableDownloads: original,
    );
    addTearDown(portable.dispose);
    final task = await portable.addTask(title: '移动测试', url: playlistUrl);
    await _waitFor(
      () => portable.tasks.single.status == DownloadStatus.completed,
    );
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('downloads_v1')!) as List;
    final fileName = p.basename(task.savePath);
    expect(saved.single['savePath'], fileName);

    final moved = await original.rename(p.join(tempDir.path, 'moved'));
    final reopened = DownloadService(portableDownloads: moved);
    addTearDown(reopened.dispose);
    await reopened.init();
    expect(reopened.tasks.single.savePath, p.join(moved.path, fileName));
    expect(await File(reopened.tasks.single.savePath).readAsBytes(), [
      1,
      2,
      3,
      4,
      5,
    ]);
  });

  test('下载失败标记 failed，补齐数据后可重试成功', () async {
    adapter.responses.remove('https://cdn.test/hls/s1.ts');

    await service.addTask(title: '失败重试', url: playlistUrl);
    await _waitFor(() => service.tasks.single.status == DownloadStatus.failed);
    expect(service.tasks.single.error, isNotNull);
    expect(service.tasks.single.progress, lessThan(1));

    adapter.responses['https://cdn.test/hls/s1.ts'] = [4, 5];
    service.resumeTask(service.tasks.single.id);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    expect(File(service.tasks.single.savePath).readAsBytesSync(), [
      1,
      2,
      3,
      4,
      5,
    ]);
  });

  test('快速继续等待上一轮退出，删除仍能取消当前下载', () async {
    final downloader = _ControlledDownloader();
    final worker = DownloadService(
      downloader: downloader,
      baseDirectory: () async => tempDir,
    );
    addTearDown(worker.dispose);
    final task = await worker.addTask(title: '急停重试', url: playlistUrl);
    worker.pauseTask(task.id);
    worker.resumeTask(task.id);
    expect(downloader.calls, hasLength(1));
    expect(worker.tasks.single.status, DownloadStatus.queued);
    downloader.calls.first.pending.completeError(StateError('旧任务结束'));
    await _waitFor(() => downloader.calls.length == 2);
    final deletion = worker.removeTask(task.id);
    expect(downloader.calls.last.token.isCancelled, isTrue);
    expect(worker.tasks, hasLength(1));
    downloader.calls.last.pending.completeError(StateError('新任务结束'));
    await deletion;
    expect(worker.tasks, isEmpty);
  });

  test('重新打开已移走的下载时标记文件缺失', () async {
    await service.addTask(title: '外部移走', url: playlistUrl);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    await File(service.tasks.single.savePath).delete();
    final reopened = DownloadService(baseDirectory: () async => tempDir);
    addTearDown(reopened.dispose);
    await reopened.init();
    expect(reopened.tasks.single.status.name, 'missing');
  });

  test('直链视频保存为真实容器而不是 HLS 分片', () async {
    const url = 'https://cdn.test/signed-media?auth=example';
    final bytes = [0, 0, 0, 16, 102, 116, 121, 112, 105, 115, 111, 109];
    adapter.responses[url] = bytes;
    adapter.contentTypes[url] = 'video/mp4';
    await service.addTask(title: '直链', url: url);
    await _waitFor(
      () => [
        DownloadStatus.completed,
        DownloadStatus.failed,
      ].contains(service.tasks.single.status),
    );
    final task = service.tasks.single;
    expect(task.status, DownloadStatus.completed, reason: task.error);
    expect(task.savePath, endsWith('.mp4'));
    expect(await File(task.savePath).readAsBytes(), bytes);
  });

  test('重启后用自定义目录下载，保留原有任务的路径', () async {
    await service.addTask(title: '旧任务', url: playlistUrl);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    final oldPath = service.tasks.single.savePath;
    final customPath = p.join(tempDir.path, 'new-downloads');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'download_settings_v1',
      jsonEncode({'directory': customPath}),
    );
    final reopened = DownloadService(
      downloader: M3u8Downloader(dio: Dio()..httpClientAdapter = adapter),
      baseDirectory: () async => tempDir,
    );
    addTearDown(reopened.dispose);
    await reopened.init();
    final task = await reopened.addTask(title: '新任务', url: playlistUrl);
    await _waitFor(
      () => reopened.tasks.every(
        (item) => item.status == DownloadStatus.completed,
      ),
    );
    expect(p.dirname(task.savePath), customPath);
    expect(reopened.tasks.last.savePath, oldPath);
  });

  test('限速时显示收到的实时速度，关闭限速后任务可完成', () async {
    const url = 'https://cdn.test/sample.mp4';
    final bytes = <int>[
      0,
      0,
      0,
      16,
      102,
      116,
      121,
      112,
      ...List.filled(16384, 1),
    ];
    adapter.responses[url] = bytes;
    await service.saveSettings(
      const DownloadSettings(limitBytesPerSecond: 4096),
    );
    await service.addTask(title: '限速', url: url);
    await _waitFor(() => service.tasks.single.bytesPerSecond > 0);
    expect(service.tasks.single.status, DownloadStatus.downloading);
    expect(service.tasks.single.bytesPerSecond, lessThan(bytes.length));
    await service.saveSettings(const DownloadSettings());
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    expect(service.tasks.single.bytesPerSecond, 0);
  });

  test('Windows 不允许删除时清除下载保留任务并显示错误', () async {
    await service.addTask(title: '占用测试', url: playlistUrl);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    final saved = service.tasks.single;
    final unlock = _holdWindowsFile(saved.savePath);
    try {
      await service.clearCompleted();
      expect(File(saved.savePath).existsSync(), isTrue);
      expect(service.tasks.single.id, saved.id);
      expect(service.tasks.single.error, contains('无法删除'));
    } finally {
      unlock();
    }
    await service.clearCompleted();
    expect(service.tasks, isEmpty);
  }, skip: !Platform.isWindows);

  test('删除任务会清理已下载文件', () async {
    await service.addTask(title: '删除测试', url: playlistUrl);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    final savePath = service.tasks.single.savePath;

    await service.removeTask(service.tasks.single.id);

    expect(service.tasks, isEmpty);
    expect(File(savePath).existsSync(), isFalse);
    expect(Directory('$savePath.segments').existsSync(), isFalse);
  });

  test('暂停后保留当前进度，继续下载从断点完成', () async {
    // 第二个分片故意变慢，留出"下载中暂停"的窗口。
    adapter.delays['https://cdn.test/hls/s1.ts'] = const Duration(
      milliseconds: 500,
    );

    final task = await service.addTask(title: '暂停进度', url: playlistUrl);
    // 2 个分片、并发 1：第一个完成后进度应为 0.5
    await _waitFor(() => service.tasks.single.progress >= 0.5);
    service.pauseTask(task.id);
    await _waitFor(() => service.tasks.single.status == DownloadStatus.paused);

    // 回归点：暂停后进度不能被重置为 0（旧实现用 _run 开始时的任务副本覆盖）
    expect(service.tasks.single.progress, greaterThanOrEqualTo(0.5));

    final prefs = await SharedPreferences.getInstance();
    await _waitFor(() => prefs.getString('downloads_v1') != null);
    final persisted = jsonDecode(prefs.getString('downloads_v1')!) as List;
    final persistedProgress =
        ((persisted.first as Map)['progress'] as num).toDouble();
    expect(persistedProgress, greaterThanOrEqualTo(0.5));

    service.resumeTask(task.id);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    expect(File(service.tasks.single.savePath).readAsBytesSync(), [
      1,
      2,
      3,
      4,
      5,
    ]);
  });

  test('任务持久化：重启后恢复，未完成任务标记为暂停', () async {
    await service.addTask(title: '持久化测试', url: playlistUrl);
    await _waitFor(
      () => service.tasks.single.status == DownloadStatus.completed,
    );
    final prefs = await SharedPreferences.getInstance();
    await _waitFor(() => prefs.getString('downloads_v1') != null);
    service.dispose();

    final restarted = DownloadService(
      downloader: M3u8Downloader(dio: Dio()..httpClientAdapter = adapter),
      baseDirectory: () async => tempDir,
    );
    await restarted.init();
    expect(restarted.tasks.single.title, '持久化测试');
    expect(restarted.tasks.single.status, DownloadStatus.completed);
    restarted.dispose();

    // 手工写入一个"下载中"任务，模拟异常退出后的恢复
    final raw = jsonDecode(prefs.getString('downloads_v1')!) as List;
    final legacy = Map<String, dynamic>.from(raw.first as Map);
    legacy['status'] = 'downloading';
    await prefs.setString('downloads_v1', jsonEncode([legacy]));
    final restored = DownloadService(
      downloader: M3u8Downloader(dio: Dio()..httpClientAdapter = adapter),
      baseDirectory: () async => tempDir,
    );
    await restored.init();
    expect(restored.tasks.single.status, DownloadStatus.paused);
    restored.dispose();
  });
}
