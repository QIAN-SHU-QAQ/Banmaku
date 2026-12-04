import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';

import '../core/network/http_client.dart';

const _repository = 'QIAN-SHU-QAQ/Banmaku';
const _latestRelease =
    'https://api.github.com/repos/$_repository/releases/latest';

class AppUpdate {
  const AppUpdate({
    required this.tag,
    required this.version,
    required this.notes,
    required this.releasePage,
    this.installer,
  });

  final String tag;
  final String version;
  final String notes;
  final Uri releasePage;
  final Uri? installer;
}

class AppUpdateService {
  AppUpdateService({
    String? Function()? readInstalledVersion,
    Future<Object?> Function()? loadLatestRelease,
  }) : _readInstalledVersion = readInstalledVersion ?? readWindowsAppVersion,
       _loadLatestRelease = loadLatestRelease ?? _fetchLatestRelease;

  final String? Function() _readInstalledVersion;
  final Future<Object?> Function() _loadLatestRelease;
  final Set<String> _shownTags = {};
  Future<AppUpdate?>? _inProgress;
  bool _promptOpen = false;

  late final String? installedVersion = _readInstalledVersion();

  bool markPromptShown(String tag) => _shownTags.add(tag);

  Future<void> showPrompt(Future<void> Function() present) async {
    if (_promptOpen) return;
    _promptOpen = true;
    try {
      await present();
    } finally {
      _promptOpen = false;
    }
  }

  Future<AppUpdate?> check() {
    return _inProgress ??= _checkLatest().whenComplete(
      () => _inProgress = null,
    );
  }

  Future<AppUpdate?> _checkLatest() async {
    final current = _Version.parse(installedVersion);
    if (current == null) throw const FormatException('无法读取当前版本');
    final payload = await _loadLatestRelease();
    if (payload is! Map) throw const FormatException('发布信息格式异常');
    if (payload['draft'] == true || payload['prerelease'] == true) return null;

    final tag = payload['tag_name'];
    final latest = _Version.parse(tag);
    if (tag is! String || latest == null) {
      throw const FormatException('发布版本号无效');
    }
    if (latest.isPreview || latest.compareTo(current) <= 0) return null;

    final version = latest.normalized;
    final releasePage = Uri.https(
      'github.com',
      '/$_repository/releases/tag/$tag',
    );
    final filename = 'Banmaku-$version-windows-x64-portable.exe';
    final installer = Uri.https(
      'github.com',
      '/$_repository/releases/download/$tag/$filename',
    );
    final assets = payload['assets'];
    final hasInstaller =
        assets is List &&
        assets.any(
          (asset) =>
              asset is Map &&
              asset['name'] == filename &&
              Uri.tryParse(asset['browser_download_url']?.toString() ?? '') ==
                  installer,
        );
    final notes = payload['body'];
    return AppUpdate(
      tag: tag,
      version: version,
      notes: notes is String ? notes.trim() : '',
      releasePage: releasePage,
      installer: hasInstaller ? installer : null,
    );
  }
}

Future<Object?> _fetchLatestRelease() async {
  final token = CancelToken();
  final request = HttpClient().get<Object?>(
    _latestRelease,
    cancelToken: token,
    options: Options(
      headers: const {'Accept': 'application/vnd.github+json'},
      receiveTimeout: const Duration(seconds: 8),
    ),
  );
  final response = await request.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      token.cancel('update check timed out');
      throw const FormatException('检查更新超时');
    },
  );
  return response.data;
}

class _Version implements Comparable<_Version> {
  const _Version(this.numbers, this.isPreview);

  static final _pattern = RegExp(
    r'^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*)?(?:\+[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*)?$',
  );

  final List<int> numbers;
  final bool isPreview;

  String get normalized => numbers.join('.');

  static _Version? parse(Object? text) {
    if (text is! String) return null;
    final match = _pattern.firstMatch(text);
    if (match == null) return null;
    final numbers = [for (var i = 1; i <= 3; i++) int.tryParse(match[i]!)];
    if (numbers.contains(null)) return null;
    return _Version(numbers.cast<int>(), match[4] != null);
  }

  @override
  int compareTo(_Version other) {
    for (var i = 0; i < numbers.length; i++) {
      final comparison = numbers[i].compareTo(other.numbers[i]);
      if (comparison != 0) return comparison;
    }
    return (isPreview ? 0 : 1).compareTo(other.isPreview ? 0 : 1);
  }
}

/// Matches the ProductVersion field authored in windows/runner/Runner.rc.
String? readWindowsAppVersion([String? executablePath]) {
  if (!Platform.isWindows) return null;
  final versionDll = DynamicLibrary.open('version.dll');
  final getSize = versionDll.lookupFunction<
    Uint32 Function(Pointer<Utf16>, Pointer<Uint32>),
    int Function(Pointer<Utf16>, Pointer<Uint32>)
  >('GetFileVersionInfoSizeW');
  final getInfo = versionDll.lookupFunction<
    Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>)
  >('GetFileVersionInfoW');
  final query = versionDll.lookupFunction<
    Int32 Function(
      Pointer<Void>,
      Pointer<Utf16>,
      Pointer<Pointer<Utf16>>,
      Pointer<Uint32>,
    ),
    int Function(
      Pointer<Void>,
      Pointer<Utf16>,
      Pointer<Pointer<Utf16>>,
      Pointer<Uint32>,
    )
  >('VerQueryValueW');

  return using((arena) {
    final path = (executablePath ?? Platform.resolvedExecutable).toNativeUtf16(
      allocator: arena,
    );
    final size = getSize(path, nullptr);
    if (size == 0) return null;
    final data = arena<Uint8>(size).cast<Void>();
    if (getInfo(path, 0, size, data) == 0) return null;
    final key = r'\StringFileInfo\040904e4\ProductVersion'.toNativeUtf16(
      allocator: arena,
    );
    final text = arena<Pointer<Utf16>>();
    final length = arena<Uint32>();
    if (query(data, key, text, length) == 0 || length.value <= 1) return null;
    return text.value.toDartString().trim();
  });
}
