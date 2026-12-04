import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Anonymous public metadata services. Account credentials are never accepted.
class CatalogServiceSettings {
  const CatalogServiceSettings({this.customApiOrigin, this.customImageOrigin});

  final String? customApiOrigin;
  final String? customImageOrigin;
  static const defaultApiOrigins = [
    'https://bgmapi.anibt.net',
    'https://api.bgm.tv',
  ];
  static const defaultImageOrigins = [
    'https://bgmimg.anibt.net',
    'https://lain.bgm.tv',
  ];
  static const _key = 'catalog_services_v1';
  static final current = ValueNotifier(const CatalogServiceSettings());

  List<String> get apiOrigins => [
    ...{if (customApiOrigin != null) customApiOrigin!, ...defaultApiOrigins},
  ];
  List<String> get imageOrigins => [
    ...{
      if (customImageOrigin != null) customImageOrigin!,
      ...defaultImageOrigins,
    },
  ];
  Set<String> get hosts =>
      {
        ...apiOrigins,
        ...imageOrigins,
      }.map((origin) => Uri.parse(origin).host).toSet();

  /// Accept a bounded HTTPS origin; paths, account secrets and query strings
  /// cannot silently change public requests or redirect them to an auth API.
  static String? parseOrigin(String text) {
    final value = text.trim();
    if (value.isEmpty ||
        value.length > 255 ||
        value.contains('@') ||
        RegExp(r'\s').hasMatch(value)) {
      return null;
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.isScheme('https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.port < 1 ||
        uri.port > 65535) {
      return null;
    }
    final host = uri.host;
    if (InternetAddress.tryParse(host) == null &&
        !host
            .split('.')
            .every(
              (label) => RegExp(
                r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$',
              ).hasMatch(label),
            )) {
      return null;
    }
    return uri.replace(path: '').toString();
  }

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) {
        current.value = const CatalogServiceSettings();
        return;
      }
      final data = jsonDecode(raw);
      if (data is! Map || data['version'] != 1) {
        throw const FormatException('service settings');
      }
      current.value = CatalogServiceSettings(
        customApiOrigin:
            data['api'] is String ? parseOrigin(data['api']) : null,
        customImageOrigin:
            data['image'] is String ? parseOrigin(data['image']) : null,
      );
    } catch (_) {
      current.value = const CatalogServiceSettings();
    }
  }

  static Future<void> save(CatalogServiceSettings settings) async {
    final api = settings.customApiOrigin;
    final image = settings.customImageOrigin;
    if ((api != null && parseOrigin(api) == null) ||
        (image != null && parseOrigin(image) == null)) {
      throw const FormatException('请输入不含路径或凭据的 HTTPS 服务地址');
    }
    final normalized = CatalogServiceSettings(
      customApiOrigin: api == null ? null : parseOrigin(api),
      customImageOrigin: image == null ? null : parseOrigin(image),
    );
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _key,
      jsonEncode({
        'version': 1,
        'api': normalized.customApiOrigin,
        'image': normalized.customImageOrigin,
      }),
    );
    if (!saved) throw StateError('无法保存作品服务配置');
    current.value = normalized;
  }
}
