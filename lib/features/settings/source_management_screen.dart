import 'package:flutter/material.dart';
import '../../shared/widgets/desktop_page_header.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/scraper_provider.dart';
import '../../services/database_service.dart';
import '../../services/scraper/lziapi_scraper.dart';
import '../../services/scraper/source_config.dart';
import '../../services/source_subscription.dart';

/// 数据源管理：内置源启停和连接测试，支持添加自定义 MacCMS 源。
class SourceManagementScreen extends ConsumerStatefulWidget {
  const SourceManagementScreen({super.key});

  @override
  ConsumerState<SourceManagementScreen> createState() =>
      _SourceManagementScreenState();
}

class _SourceSubscriptionDialog extends StatefulWidget {
  const _SourceSubscriptionDialog({required this.service});
  final SourceSubscription service;
  @override
  State<_SourceSubscriptionDialog> createState() =>
      _SourceSubscriptionDialogState();
}

class _SourceSubscriptionDialogState extends State<_SourceSubscriptionDialog> {
  final _url = TextEditingController();
  SourceSubscriptionSettings? _settings;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final settings = await widget.service.load();
      if (!mounted) return;
      _url.text = settings.url ?? '';
      setState(() {
        _settings = settings;
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    widget.service.cancelPending();
    _url.dispose();
    super.dispose();
  }

  Future<void> _save({required bool refresh}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (refresh) {
        await widget.service.refresh(_url.text);
      } else {
        await widget.service.saveUrl(_url.text);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final manifest = _settings?.manifest;
    return AlertDialog(
      title: const Text('片源订阅配置与更新'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('仅从你配置的地址更新。更新失败会保留当前片源；移除的订阅源会停用并保留历史身份。'),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: '订阅 HTTPS 地址（可选）'),
            ),
            const SizedBox(height: 8),
            Text(
              manifest == null
                  ? '尚未应用远程订阅'
                  : '当前有效版本：${manifest.id} · ${manifest.version}',
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            widget.service.cancelPending();
            Navigator.pop(context, false);
          },
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _busy ? null : () => _save(refresh: false),
          child: const Text('保存地址'),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _save(refresh: true),
          child: const Text('更新片源'),
        ),
      ],
    );
  }
}

class _SourceManagementScreenState
    extends ConsumerState<SourceManagementScreen> {
  final _subscription = SourceSubscription();

  @override
  void dispose() {
    _subscription.dispose();
    super.dispose();
  }

  Future<void> _showSubscription() async {
    final applied = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SourceSubscriptionDialog(service: _subscription),
    );
    if (!mounted || applied != true) return;
    ref.read(sourceVersionProvider.notifier).state++;
    _snack('片源订阅配置已保存');
  }

  Future<void> _restoreDefaults() async {
    final db = DatabaseService();
    final current = db.getSources();
    final restored = SourceConfig.withMissingDefaults(current);
    final added = restored.length - current.length;
    if (added == 0) {
      _snack('默认片源已齐全');
      return;
    }
    await db.saveSources(restored);
    if (!mounted) return;
    ref.read(sourceVersionProvider.notifier).state++;
    _snack('已补回 $added 个默认片源');
  }

  Future<void> _toggleSource(SourceConfig source, bool enabled) async {
    final db = DatabaseService();
    final sources =
        db
            .getSources()
            .map((s) => s.id == source.id ? s.copyWith(enabled: enabled) : s)
            .toList();
    if (!sources.any((s) => s.enabled)) {
      _snack('至少保留一个启用的数据源');
      return;
    }
    await db.saveSources(sources);
    if (!mounted) return;
    ref.read(sourceVersionProvider.notifier).state++;
  }

  Future<void> _deleteSource(SourceConfig source) async {
    if (SourceSubscription.isManagedId(source.id)) {
      await _toggleSource(source, false);
      return;
    }
    final db = DatabaseService();
    final sources = db.getSources().where((s) => s.id != source.id).toList();
    if (!sources.any((s) => s.enabled)) {
      _snack('至少保留一个启用的数据源');
      return;
    }
    await db.saveSources(sources);
    if (db.getActiveSourceId() == source.id) {
      final fallback = sources.firstWhere(
        (s) => s.enabled,
        orElse: () => sources.first,
      );
      await db.setActiveSourceId(fallback.id);
    }
    if (!mounted) return;
    ref.read(sourceVersionProvider.notifier).state++;
    _snack('已删除 ${source.name}');
  }

  Future<void> _testSource(SourceConfig source) async {
    _snack('正在测试 ${source.name} ...');
    final started = DateTime.now();
    try {
      final videos = await LziApiScraper(
        primary: source.copyWith(enabled: true),
        fallbacks: const [],
        allowListFallback: false,
        allowDetailPlaybackSubstitution: false,
      ).getHome(page: 1).timeout(const Duration(seconds: 15));
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      _snack(
        videos.isEmpty
            ? '${source.name}：可连接，但没有返回数据'
            : '${source.name}：接口可达，${videos.length} 条 / ${elapsed}ms',
      );
    } catch (e) {
      _snack('${source.name}：失败（$e）');
    }
  }

  Future<void> _showAddDialog() async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('添加数据源'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: '名称'),
                ),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: 'maccms API 地址',
                    hintText: 'https://example.com/api.php/provide/vod/',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('添加'),
              ),
            ],
          ),
    );
    if (confirmed != true) return;
    if (!mounted) return;

    final name = nameController.text.trim();
    var url = urlController.text.trim();
    if (name.isEmpty || url.isEmpty) {
      _snack('名称和地址不能为空');
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      _snack('地址需以 http(s):// 开头');
      return;
    }
    if (!url.endsWith('/')) url = '$url/';

    final db = DatabaseService();
    final sources = [
      ...db.getSources(),
      SourceConfig(
        id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        baseUrl: url,
      ),
    ];
    await db.saveSources(sources);
    if (!mounted) return;
    ref.read(sourceVersionProvider.notifier).state++;
    _snack('已添加 $name');
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(sourceConfigsProvider);
    final enabled = ref.watch(enabledSourcesProvider);
    final colors = Theme.of(context).colorScheme;

    return DesktopPage(
      title: '数据源管理',
      leading: const BackButton(),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Text(
                '搜索会同时查询已启用的 ${enabled.length} 个片源。',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
              const SizedBox(height: 12),
              for (final source in sources) _sourceTile(source),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.sync_rounded),
                title: const Text('片源订阅'),
                subtitle: const Text('可选 HTTPS 配置地址，手动更新并保留启停状态'),
                onTap: _showSubscription,
              ),
              ListTile(
                leading: const Icon(Icons.add_circle_outline),
                title: const Text('添加自定义源'),
                subtitle: const Text('填入 maccms 风格 API 地址'),
                onTap: _showAddDialog,
              ),
              ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text('恢复默认片源'),
                subtitle: const Text(
                  '补回缺少的内置片源，保留现有配置 · ${SourceConfig.defaultsVersion}',
                ),
                onTap: _restoreDefaults,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceTile(SourceConfig source) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          ListTile(
            title: Text(source.name),
            subtitle: Text(
              source.baseUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            trailing: Switch(
              value: source.enabled,
              onChanged: (value) => _toggleSource(source, value),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: () => _testSource(source),
                icon: const Icon(Icons.speed, size: 18),
                label: const Text('测试'),
              ),
              TextButton.icon(
                onPressed: () => _deleteSource(source),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(
                  SourceSubscription.isManagedId(source.id) ? '停用' : '删除',
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ],
      ),
    );
  }
}
