import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';

import '../../core/network/windows_proxy.dart';
import '../../providers/bangumi_provider.dart';
import '../../services/catalog_service_settings.dart';
import '../../services/catalog_diagnostics.dart';

class NetworkSettingsTile extends ConsumerStatefulWidget {
  const NetworkSettingsTile({super.key});

  @override
  ConsumerState<NetworkSettingsTile> createState() =>
      _NetworkSettingsTileState();
}

class _NetworkSettingsTileState extends ConsumerState<NetworkSettingsTile> {
  static const _labels = {
    PlaybackProxyMode.system: '跟随系统',
    PlaybackProxyMode.direct: '直连',
    PlaybackProxyMode.bangumiOnly: '仅 Bangumi 使用代理',
    PlaybackProxyMode.manual: '自定义 HTTP 代理',
  };

  Future<void> _configureServices() async {
    var api = CatalogServiceSettings.current.value.customApiOrigin ?? '';
    var image = CatalogServiceSettings.current.value.customImageOrigin ?? '';
    String? error;
    final selected = await showDialog<CatalogServiceSettings>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, update) => AlertDialog(
                  title: const Text('作品与图片服务'),
                  scrollable: true,
                  content: SizedBox(
                    width: 420,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('留空时使用公开镜像和原站。自定义服务需要兼容 Bangumi 公开接口。'),
                        const SizedBox(height: 16),
                        TextFormField(
                          initialValue: api,
                          onChanged: (value) => api = value,
                          decoration: const InputDecoration(
                            labelText: '作品 API 服务',
                            hintText: 'https://api.example.com',
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          initialValue: image,
                          onChanged: (value) => image = value,
                          decoration: const InputDecoration(
                            labelText: '图片服务',
                            hintText: 'https://images.example.com',
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text('仅填写 HTTPS 域名和可选端口，不含路径、账号或密钥。'),
                        if (error != null)
                          Text(
                            error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () {
                        update(() {
                          api = '';
                          image = '';
                          error = null;
                        });
                        Navigator.of(
                          context,
                        ).pop(const CatalogServiceSettings());
                      },
                      child: const Text('恢复默认'),
                    ),
                    TextButton(
                      onPressed: Navigator.of(context).pop,
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () {
                        final parsedApi =
                            api.trim().isEmpty
                                ? null
                                : CatalogServiceSettings.parseOrigin(api);
                        final parsedImage =
                            image.trim().isEmpty
                                ? null
                                : CatalogServiceSettings.parseOrigin(image);
                        if ((api.trim().isNotEmpty && parsedApi == null) ||
                            (image.trim().isNotEmpty && parsedImage == null)) {
                          update(() => error = '请输入不含路径或凭据的 HTTPS 服务地址');
                          return;
                        }
                        Navigator.of(context).pop(
                          CatalogServiceSettings(
                            customApiOrigin: parsedApi,
                            customImageOrigin: parsedImage,
                          ),
                        );
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
          ),
    );
    if (!mounted || selected == null) return;
    try {
      await CatalogServiceSettings.save(selected);
      if (!mounted) return;
      ref.invalidate(bangumiApiProvider);
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('作品与图片服务已保存')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('作品服务配置保存失败')));
      }
    }
  }

  Future<void> _diagnose() => showDialog<void>(
    context: context,
    builder: (_) => const _CatalogDiagnosticsDialog(),
  );

  Future<void> _configure() async {
    final settings = PlaybackProxy.current;
    var mode = settings.mode;
    var address = settings.address?.toString() ?? '';
    String? error;
    final selected = await showDialog<PlaybackProxySettings>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, update) => AlertDialog(
                  title: const Text('网络连接'),
                  scrollable: true,
                  content: SizedBox(
                    width: 360,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DropdownButtonFormField<PlaybackProxyMode>(
                          value: mode,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '连接方式'),
                          items: [
                            for (final entry in _labels.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          onChanged:
                              (value) => update(() {
                                mode = value!;
                                error = null;
                              }),
                        ),
                        if (mode == PlaybackProxyMode.manual ||
                            mode == PlaybackProxyMode.bangumiOnly) ...[
                          const SizedBox(height: 16),
                          TextFormField(
                            initialValue: address,
                            onChanged: (value) => address = value,
                            decoration: InputDecoration(
                              labelText: '代理地址',
                              hintText: 'http://127.0.0.1:7890',
                              helperText:
                                  mode == PlaybackProxyMode.bangumiOnly
                                      ? '留空时读取系统代理。片源和媒体直连。'
                                      : null,
                              errorText: error,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        TextButton.icon(
                          onPressed: _configureServices,
                          icon: const Icon(Icons.dns_outlined),
                          label: const Text('作品与图片服务'),
                        ),
                        TextButton.icon(
                          onPressed: _diagnose,
                          icon: const Icon(Icons.network_check),
                          label: const Text('检查资料与图片服务'),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: Navigator.of(context).pop,
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () {
                        final parsed = PlaybackProxySettings.parseAddress(
                          address,
                        );
                        if (parsed == null &&
                            (mode == PlaybackProxyMode.manual ||
                                (mode == PlaybackProxyMode.bangumiOnly &&
                                    address.trim().isNotEmpty))) {
                          update(() => error = '请输入 HTTP 代理地址和端口');
                          return;
                        }
                        Navigator.of(
                          context,
                        ).pop(PlaybackProxySettings(mode, address: parsed));
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
          ),
    );
    if (!mounted || selected == null) return;
    try {
      await PlaybackProxy.save(selected);
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存网络连接失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.public_outlined, size: 20),
    title: const Text('网络连接'),
    subtitle: Text(
      PlaybackProxy.hasExplicitSettings
          ? _labels[PlaybackProxy.current.mode]!
          : '公开资料自动直连 · 可配置服务并检查连通性',
    ),
    onTap: _configure,
  );
}

class _CatalogDiagnosticsDialog extends StatefulWidget {
  const _CatalogDiagnosticsDialog();
  @override
  State<_CatalogDiagnosticsDialog> createState() =>
      _CatalogDiagnosticsDialogState();
}

class _CatalogDiagnosticsDialogState extends State<_CatalogDiagnosticsDialog> {
  final _diagnostics = CatalogDiagnostics();
  final _results = <(CatalogDiagnosticKind, String), CatalogDiagnosticResult>{};
  final _tokens = <(CatalogDiagnosticKind, String), CancelToken>{};
  late final _targets = [
    for (final origin in CatalogServiceSettings.current.value.apiOrigins)
      (CatalogDiagnosticKind.api, origin),
    for (final origin in CatalogServiceSettings.current.value.imageOrigins)
      (CatalogDiagnosticKind.image, origin),
  ];

  @override
  void initState() {
    super.initState();
    for (final target in _targets) {
      _check(target);
    }
  }

  Future<void> _check((CatalogDiagnosticKind, String) target) async {
    _tokens[target]?.cancel();
    final token = _tokens[target] = CancelToken();
    setState(() => _results.remove(target));
    final result = await _diagnostics.probe(
      target.$1,
      target.$2,
      cancelToken: token,
    );
    if (!mounted || token.isCancelled || _tokens[target] != token) return;
    setState(() => _results[target] = result);
  }

  @override
  void dispose() {
    for (final token in _tokens.values) {
      token.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('资料与图片服务检查'),
    content: SizedBox(
      width: 600,
      height: 420,
      child: ListView(
        children: [
          Text(
            PlaybackProxy.hasExplicitSettings
                ? '当前连接：${_NetworkSettingsTileState._labels[PlaybackProxy.current.mode]}'
                : '当前连接：公开服务自动直连',
          ),
          const SizedBox(height: 8),
          const Text('逐项检查作品搜索和图片解码。片源媒体和实际播放请在片源管理中检查。'),
          const SizedBox(height: 12),
          for (final target in _targets) _resultTile(target),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: Navigator.of(context).pop, child: const Text('关闭')),
    ],
  );

  Widget _resultTile((CatalogDiagnosticKind, String) target) {
    final result = _results[target];
    final label = target.$1 == CatalogDiagnosticKind.api ? '作品服务' : '图片服务';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  result == null
                      ? Icons.hourglass_empty
                      : result.success
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  size: 18,
                  color:
                      result?.success == false
                          ? Theme.of(context).colorScheme.error
                          : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('$label · ${Uri.parse(target.$2).authority}'),
                ),
                if (result != null)
                  TextButton(
                    onPressed: () => _check(target),
                    child: const Text('重新检查'),
                  ),
              ],
            ),
            if (result == null)
              const Text('检查中…')
            else ...[
              Text(
                '${result.stage} · ${result.detail} · ${result.elapsed.inMilliseconds} ms',
              ),
              if (result.statusCode != null) Text('HTTP ${result.statusCode}'),
              SelectableText(
                result.endpoint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
