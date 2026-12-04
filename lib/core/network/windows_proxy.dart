import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/catalog_service_settings.dart';

enum PlaybackProxyMode { system, direct, manual, bangumiOnly }

class PlaybackProxySettings {
  const PlaybackProxySettings(this.mode, {this.address});

  final PlaybackProxyMode mode;
  final Uri? address;

  bool get usesSystemProxy =>
      mode == PlaybackProxyMode.system ||
      (mode == PlaybackProxyMode.bangumiOnly && address == null);

  bool requiresDirectConnection(Uri uri) =>
      mode == PlaybackProxyMode.direct ||
      (mode == PlaybackProxyMode.bangumiOnly &&
          !PlaybackProxy.publicCatalogHosts.contains(uri.host));

  static Uri? parseAddress(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'http://$value');
    if (uri == null ||
        !uri.isScheme('http') ||
        uri.host.isEmpty ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return uri.replace(path: '');
  }

  String resolve(
    Uri uri, {
    WindowsProxy? system,
    Map<String, String> environment = const {},
  }) {
    if (uri.host == 'localhost' ||
        InternetAddress.tryParse(uri.host)?.isLoopback == true ||
        requiresDirectConnection(uri)) {
      return 'DIRECT';
    }
    if (usesSystemProxy) {
      return (system ?? const WindowsProxy('', '')).findProxy(
        uri,
        environment: environment,
      );
    }
    final proxy = address;
    if (proxy == null) return 'DIRECT';
    final host = proxy.host.contains(':') ? '[${proxy.host}]' : proxy.host;
    return 'PROXY $host:${proxy.port}';
  }
}

class PlaybackProxy {
  static const _key = 'network_proxy_v1';
  static Set<String> get publicCatalogHosts =>
      CatalogServiceSettings.current.value.hosts;
  static bool hasExplicitSettings = false;
  static PlaybackProxySettings current = const PlaybackProxySettings(
    PlaybackProxyMode.system,
  );
  static WindowsProxy? _system;

  static Future<void> install() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_key);
    hasExplicitSettings = saved != null;
    final mode =
        PlaybackProxyMode.values
            .where((mode) => mode.name == saved?.firstOrNull)
            .firstOrNull;
    current = PlaybackProxySettings(
      mode ?? PlaybackProxyMode.system,
      address:
          saved?.length == 2
              ? PlaybackProxySettings.parseAddress(saved![1])
              : null,
    );
    refreshSystem();
    HttpOverrides.global = _WindowsHttpOverrides();
  }

  static void refreshSystem() {
    if (!Platform.isWindows || !current.usesSystemProxy) return;
    try {
      _system = WindowsProxy.read();
    } catch (_) {
      _system = null;
    }
  }

  static Future<void> save(PlaybackProxySettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setStringList(_key, [
      settings.mode.name,
      settings.address?.toString() ?? '',
    ]);
    if (!saved) throw StateError('无法保存网络配置');
    current = settings;
    hasExplicitSettings = true;
    refreshSystem();
  }

  static String resolve(Uri uri) {
    // First-run catalog access uses public direct routes. An explicit choice
    // always retains its meaning, including a user's selected system proxy.
    if (!hasExplicitSettings && publicCatalogHosts.contains(uri.host)) {
      return 'DIRECT';
    }
    return current.resolve(
      uri,
      system: _system,
      environment: Platform.environment,
    );
  }
}

class WindowsProxy {
  const WindowsProxy(this.server, this.bypass);

  final String server;
  final String bypass;

  static WindowsProxy? read() {
    final getConfig = DynamicLibrary.open('winhttp.dll').lookupFunction<
      Int32 Function(Pointer<_WinHttpProxyConfig>),
      int Function(Pointer<_WinHttpProxyConfig>)
    >('WinHttpGetIEProxyConfigForCurrentUser');
    final free = DynamicLibrary.open('kernel32.dll').lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('GlobalFree');
    final config = calloc<_WinHttpProxyConfig>();
    try {
      if (getConfig(config) == 0 || config.ref.proxy == nullptr) return null;
      final bypass = config.ref.bypass;
      return WindowsProxy(
        config.ref.proxy.toDartString(),
        bypass == nullptr ? '' : bypass.toDartString(),
      );
    } finally {
      for (final text in [
        config.ref.autoConfigUrl,
        config.ref.proxy,
        config.ref.bypass,
      ]) {
        if (text != nullptr) free(text.cast());
      }
      calloc.free(config);
    }
  }

  String findProxy(Uri uri, {Map<String, String> environment = const {}}) {
    final key = '${uri.scheme}_proxy';
    final env = environment.map(
      (key, value) => MapEntry(key.toLowerCase(), value),
    );
    if (!env.containsKey(key) && !_isBypassed(uri.host)) {
      final proxy = _serverForScheme(uri.scheme);
      if (proxy != null) env[key] = proxy;
    }
    return HttpClient.findProxyFromEnvironment(uri, environment: env);
  }

  String? _serverForScheme(String scheme) {
    String? generic;
    for (final part in server.split(';')) {
      final separator = part.indexOf('=');
      if (separator == -1) {
        if (part.trim().isNotEmpty) generic ??= part.trim();
      } else if (part.substring(0, separator).trim().toLowerCase() == scheme) {
        final address = part.substring(separator + 1).trim();
        return address.isEmpty ? null : address;
      }
    }
    return generic;
  }

  bool _isBypassed(String host) {
    for (final part in bypass.split(';')) {
      final pattern = part.trim().toLowerCase();
      if (pattern == '<local>' && !host.contains('.')) return true;
      final wildcard = RegExp.escape(pattern).replaceAll(r'\*', '.*');
      if (RegExp('^$wildcard\$').hasMatch(host)) return true;
    }
    return false;
  }
}

final class _WinHttpProxyConfig extends Struct {
  @Int32()
  external int autoDetect;

  external Pointer<Utf16> autoConfigUrl;
  external Pointer<Utf16> proxy;
  external Pointer<Utf16> bypass;
}

class _WindowsHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = PlaybackProxy.resolve;
}
