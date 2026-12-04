import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/config/branding.dart';
import 'core/network/windows_proxy.dart';
import 'core/window/player_window_bridge.dart';
import 'core/window/window_size.dart';
import 'features/player/player_window.dart';
import 'providers/download_provider.dart';
import 'services/database_service.dart';
import 'services/catalog_service_settings.dart';
import 'services/portable_profile.dart';
import 'services/prefs_bridge.dart';
import 'services/windows_profile.dart';

/// 主窗口入口。保留旧版 `--player` 参数的兼容路径。
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final notice = await rootBundle.loadString('assets/catalog/NOTICE.txt');
    yield LicenseEntryWithLineBreaks(const ['Bangumi 本地作品库'], notice);
    final artCnn = await rootBundle.loadString('assets/shaders/LICENSE');
    yield LicenseEntryWithLineBreaks(const ['ArtCNN'], artCnn);
    final anime4k = await rootBundle.loadString(
      'assets/shaders/LICENSE-Anime4K',
    );
    yield LicenseEntryWithLineBreaks(const ['Anime4K'], anime4k);
  });
  MediaKit.ensureInitialized();
  final playerArgIndex = args.indexOf('--player');
  final portable =
      Platform.isWindows
          ? PortableProfile.detect(Platform.resolvedExecutable)
          : null;
  try {
    if (portable != null) {
      if (playerArgIndex < 0) await _initializePortableProfile(portable);
      SharedPreferencesStorePlatform.instance = PortablePreferences(
        portable.preferences,
      );
      await DatabaseService().init(journalDirectory: portable.journals);
    } else {
      if (Platform.isWindows && playerArgIndex < 0) {
        final legacy = await legacyWindowsSupportDirectory();
        if (legacy != null) {
          await migrateWindowsProfile(
            legacy: legacy,
            current: await getApplicationSupportDirectory(),
          );
        }
      }
      await DatabaseService().init();
    }
    if (playerArgIndex < 0) await DatabaseService().recoverSourceSubscription();
    await PlaybackProxy.install();
    await CatalogServiceSettings.load();
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '无法打开 Banmaku 的用户数据。请检查文件夹是否可写或是否有足够空间，然后重新启动。\n\n$error',
              ),
            ),
          ),
        ),
      ),
    );
    if (Platform.isWindows) {
      await windowManager.ensureInitialized();
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      await windowManager.show();
    }
    return;
  }

  if (playerArgIndex >= 0) {
    PlayerWindowBridge.isPlayerWindow = true;
    var arguments = <String, dynamic>{};
    if (playerArgIndex + 1 < args.length) {
      try {
        final raw = args[playerArgIndex + 1];
        if (raw.isNotEmpty) {
          arguments = jsonDecode(raw) as Map<String, dynamic>;
        }
      } catch (_) {
        // 参数损坏时仍然开窗口，播放页会显示错误而不是静默退出。
      }
    }

    // 配置写入统一交给主进程，避免两个进程互相覆盖整份配置。
    // 端点文件让旧播放器在主窗口重启后自动发现新端口。
    final bridgePort = arguments['bridgePort'];
    if (portable != null || (bridgePort is int && bridgePort > 0)) {
      final endpointFile =
          portable?.bridgeEndpoint ?? await _bridgeEndpointFile();
      DatabaseService().attachBridge(
        PrefsBridgeClient(
          bridgePort is int ? bridgePort : 0,
          endpointFile: endpointFile,
        ),
      );
    }

    await windowManager.ensureInitialized();
    await windowManager.setTitle('$appDisplayName 播放器');
    await windowManager.setSize(const Size(1280, 720));
    await windowManager.center();

    runApp(PlayerWindowApp(arguments: arguments));
    return;
  }

  // 主窗口进程是唯一持久化写入方：
  // 1) 先回放播放器进程离线积压的操作（主窗口关闭期间产生）；
  // 2) 再启动配置桥，接收运行中的播放器进程发来的标量设置/语义操作；
  // 3) 配置桥启动后会把新端点写入端点文件，旧播放器重试时据此重连。
  final endpointFile = portable?.bridgeEndpoint ?? await _bridgeEndpointFile();
  await DatabaseService().flushPendingJournals();
  await PrefsBridgeServer.start(
    onSet: (key, value) => DatabaseService().applyRemoteSet(key, value),
    onRemove: (key) => DatabaseService().applyRemoteSet(key, null),
    onOps: (ops) => DatabaseService().applyRemoteOps(ops),
    validatePayload:
        (payload) async => DatabaseService().validateRemotePayload(payload),
    endpointFile: endpointFile,
  );

  WindowManager? desktopWindowManager;
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    final size = await DesktopWindowSize.load();
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        title: appDisplayName,
        size: size.initial,
        minimumSize: size.minimum,
        center: true,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    desktopWindowManager = windowManager;
  }

  runApp(
    ProviderScope(
      overrides: [
        if (portable != null)
          portableDownloadsProvider.overrideWithValue(portable.downloads),
      ],
      child: BanmakuApp(desktopWindowManager: desktopWindowManager),
    ),
  );

  if (desktopWindowManager != null) {
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await desktopWindowManager.show();
    await desktopWindowManager.focus();
  }
}

Future<void> _initializePortableProfile(PortableProfile profile) async {
  await profile.journals.create(recursive: true);
  if (!await profile.importRequest.exists()) return;
  final support = await getApplicationSupportDirectory();
  final documents = await getApplicationDocumentsDirectory();
  final preferences = File(p.join(support.path, 'shared_preferences.json'));
  final legacy = await legacyWindowsSupportDirectory();
  await profile.importLegacy(
    !await preferences.exists() && legacy != null
        ? File(p.join(legacy.path, 'shared_preferences.json'))
        : preferences,
    [
      Directory(p.join(documents.path, appDisplayName, 'Downloads')),
      legacyWindowsDownloads(documents),
    ],
  );
  await profile.importRequest.delete();
}

/// 主窗口与播放器进程共用的配置桥端点文件路径。
Future<File?> _bridgeEndpointFile() async {
  try {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}${Platform.pathSeparator}bridge_endpoint.json');
  } catch (e) {
    debugPrint('获取应用数据目录失败，配置桥将只使用固定端口: $e');
    return null;
  }
}
