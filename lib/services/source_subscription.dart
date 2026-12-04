import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'database_service.dart';
import 'scraper/source_config.dart';

/// Versioned MacCMS subscription. Remote IDs never occupy custom/built-in IDs.
class SourceManifest {
  SourceManifest._(this.id, this.version, this.sources);
  final String id;
  final int version;
  final List<SourceConfig> sources;
  static final _identifier = RegExp(r'^[a-z][a-z0-9_-]{0,39}$');
  String get _prefix => 'subscription_${id}__';

  factory SourceManifest.fromJson(Object? value) {
    if (value is! Map ||
        value['schemaVersion'] != 1 ||
        value['id'] is! String ||
        !_identifier.hasMatch(value['id'] as String) ||
        value['version'] is! int ||
        (value['version'] as int) < 1 ||
        value['sources'] is! List) {
      throw const FormatException('片源订阅格式或版本不受支持');
    }
    final id = value['id'] as String;
    final rows = value['sources'] as List;
    if (rows.length > 200) {
      throw const FormatException('订阅最多包含 200 个片源');
    }
    final ids = <String>{};
    final sources = <SourceConfig>[];
    for (final row in rows) {
      if (row is! Map ||
          row['id'] is! String ||
          !_identifier.hasMatch(row['id'] as String) ||
          !ids.add(row['id'] as String) ||
          row['name'] is! String ||
          (row['name'] as String).trim().isEmpty ||
          (row['name'] as String).length > 100 ||
          row['baseUrl'] is! String ||
          (row.containsKey('enabled') && row['enabled'] is! bool)) {
        throw const FormatException('订阅中的片源名称、标识或启用状态无效');
      }
      final url = SourceSubscription.validateUrl(row['baseUrl'] as String);
      sources.add(
        SourceConfig(
          id: 'subscription_${id}__${row['id']}',
          name: (row['name'] as String).trim(),
          baseUrl: url,
          enabled: row['enabled'] as bool? ?? true,
        ),
      );
    }
    return SourceManifest._(
      id,
      value['version'] as int,
      List.unmodifiable(sources),
    );
  }

  Map<String, Object> toJson() => {
    'schemaVersion': 1,
    'id': id,
    'version': version,
    'sources': [
      for (final source in sources)
        {...source.toJson(), 'id': source.id.substring(_prefix.length)},
    ],
  };

  List<SourceConfig> merge(
    List<SourceConfig> current, {
    required Set<String> managedIds,
  }) {
    final incoming = {for (final source in sources) source.id: source};
    final result = <SourceConfig>[];
    for (final source in current) {
      final update = incoming.remove(source.id);
      if (update != null) {
        if (!managedIds.contains(source.id)) {
          throw const FormatException('订阅片源标识与现有自定义配置冲突');
        }
        result.add(update.copyWith(enabled: source.enabled));
      } else {
        result.add(
          managedIds.contains(source.id)
              ? source.copyWith(enabled: false)
              : source,
        );
      }
    }
    result.addAll(incoming.values);
    return result;
  }
}

class SourceSubscriptionSettings {
  const SourceSubscriptionSettings({
    this.url,
    this.manifest,
    this.managedIds = const {},
    this.versions = const {},
  });
  final String? url;
  final SourceManifest? manifest;
  final Set<String> managedIds;
  final Map<String, int> versions;
  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'url': url,
    'manifest': manifest?.toJson(),
    'managedIds': managedIds.toList(),
    'versions': versions,
  };
}

class SourceSubscription {
  SourceSubscription({
    Dio? client,
    Future<String> Function(String, CancelToken)? fetchText,
    this.requestBudget = const Duration(seconds: 10),
  }) : _client =
           client ??
           Dio(BaseOptions(connectTimeout: const Duration(seconds: 5))),
       _ownsClient = client == null,
       _fetchText = fetchText;
  static const maxBytes = 1024 * 1024;
  static const _key = 'source_subscription_v1';
  static Future<void> _writes = Future.value();
  final Dio _client;
  final bool _ownsClient;
  final Future<String> Function(String, CancelToken)? _fetchText;
  final Duration requestBudget;
  CancelToken? _pending;
  bool _disposed = false;

  static bool isManagedId(String id) => id.startsWith('subscription_');
  static String validateUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        value.length > 2048) {
      throw const FormatException('请输入不含账号或片段的 HTTPS 地址');
    }
    return uri.toString();
  }

  Future<SourceSubscriptionSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return const SourceSubscriptionSettings();
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['schemaVersion'] != 1) {
        throw const FormatException('subscription settings');
      }
      return SourceSubscriptionSettings(
        url: data['url'] == null ? null : validateUrl(data['url'] as String),
        manifest:
            data['manifest'] == null
                ? null
                : SourceManifest.fromJson(data['manifest']),
        managedIds: Set<String>.from(data['managedIds'] as List),
        versions: Map<String, int>.from(data['versions'] as Map),
      );
    } on FormatException {
      return const SourceSubscriptionSettings();
    } on TypeError {
      return const SourceSubscriptionSettings();
    }
  }

  Future<T> _queued<T>(Future<T> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _save(SourceSubscriptionSettings settings) async {
    if (_disposed) throw StateError('订阅页面已关闭');
    if (DatabaseService().hasBridge) throw StateError('请在主窗口更新片源订阅');
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, jsonEncode(settings.toJson()))) {
      throw StateError('无法保存片源订阅');
    }
  }

  Future<void> saveUrl(String value) => _queued(() async {
    final url = value.trim().isEmpty ? null : validateUrl(value);
    final previous = await load();
    await _save(
      SourceSubscriptionSettings(
        url: url,
        manifest: previous.manifest,
        managedIds: previous.managedIds,
        versions: previous.versions,
      ),
    );
  });

  Future<String> _download(String url, CancelToken token) async {
    final response = await _client.get<ResponseBody>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: false,
        sendTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        headers: {'Accept': 'application/json'},
      ),
    );
    if (response.statusCode != 200 || response.data == null) {
      throw const FormatException('订阅服务器未返回有效配置');
    }
    final contentLength = int.tryParse(
      response.headers.value(Headers.contentLengthHeader) ?? '',
    );
    if (contentLength != null && contentLength > maxBytes) {
      token.cancel('Subscription too large');
      throw const FormatException('片源订阅不能超过 1 MiB');
    }
    final bytes = <int>[];
    await for (final chunk in response.data!.stream) {
      if (bytes.length + chunk.length > maxBytes) {
        token.cancel('Subscription too large');
        throw const FormatException('片源订阅不能超过 1 MiB');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  Future<SourceManifest> refresh(String value) async {
    final url = validateUrl(value);
    if (_disposed) throw StateError('订阅页面已关闭');
    if (DatabaseService().hasBridge) throw StateError('请在主窗口更新片源订阅');
    _pending?.cancel('Subscription refresh replaced');
    final token = _pending = CancelToken();
    final operation =
        _fetchText == null ? _download(url, token) : _fetchText(url, token);
    final text = await operation.timeout(
      requestBudget,
      onTimeout: () {
        token.cancel('Subscription request timed out');
        throw TimeoutException('片源订阅更新超时');
      },
    );
    if (utf8.encode(text).length > maxBytes) {
      throw const FormatException('片源订阅不能超过 1 MiB');
    }
    final manifest = SourceManifest.fromJson(jsonDecode(text));
    return _queued(() async {
      if (_disposed || token.isCancelled) throw StateError('订阅更新已取消');
      final previous = await load();
      final savedVersion = previous.versions[manifest.id];
      if (savedVersion != null && manifest.version <= savedVersion) {
        if (manifest.version == savedVersion &&
            previous.manifest?.id == manifest.id &&
            jsonEncode(previous.manifest!.toJson()) ==
                jsonEncode(manifest.toJson())) {
          await _save(
            SourceSubscriptionSettings(
              url: url,
              manifest: previous.manifest,
              managedIds: previous.managedIds,
              versions: previous.versions,
            ),
          );
          return previous.manifest!;
        }
        throw const FormatException('订阅版本未递增，保留当前有效配置');
      }
      final db = DatabaseService();
      final settings = SourceSubscriptionSettings(
        url: url,
        manifest: manifest,
        managedIds: {
          ...previous.managedIds,
          ...manifest.sources.map((source) => source.id),
        },
        versions: {...previous.versions, manifest.id: manifest.version},
      );
      await db.commitSourceSubscription((current) {
        if (_disposed || token.isCancelled) throw StateError('订阅更新已取消');
        return manifest.merge(current, managedIds: previous.managedIds);
      }, settings.toJson());
      return manifest;
    });
  }

  void dispose() {
    _disposed = true;
    _pending?.cancel('Subscription disposed');
    if (_ownsClient) _client.close(force: true);
  }

  void cancelPending() => _pending?.cancel('Subscription dialog closed');
}
