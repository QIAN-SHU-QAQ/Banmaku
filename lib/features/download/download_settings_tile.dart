import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/download_provider.dart';
import '../../services/download_service.dart';

class DownloadSettingsTile extends ConsumerStatefulWidget {
  const DownloadSettingsTile({super.key});

  @override
  ConsumerState<DownloadSettingsTile> createState() =>
      _DownloadSettingsTileState();
}

class _DownloadSettingsTileState extends ConsumerState<DownloadSettingsTile> {
  late Future<String> _directory;

  @override
  void initState() {
    super.initState();
    _directory = ref.read(downloadServiceProvider).effectiveDirectory();
  }

  Future<void> _open() async {
    final service = ref.read(downloadServiceProvider);
    await service.init();
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DownloadSettingsDialog(service: service),
    );
    if (mounted && saved == true) {
      setState(() => _directory = service.effectiveDirectory());
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _directory,
    builder:
        (context, snapshot) => ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('下载设置'),
          subtitle: Text(
            snapshot.data ?? '目录、并发与限速',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _open,
        ),
  );
}

class _DownloadSettingsDialog extends StatefulWidget {
  const _DownloadSettingsDialog({required this.service});

  final DownloadService service;

  @override
  State<_DownloadSettingsDialog> createState() =>
      _DownloadSettingsDialogState();
}

class _DownloadSettingsDialogState extends State<_DownloadSettingsDialog> {
  late final TextEditingController _directory;
  late final TextEditingController _limit;
  late int _concurrent;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final settings = widget.service.settings;
    _directory = TextEditingController(text: settings.directory ?? '');
    _limit = TextEditingController(
      text: (settings.limitBytesPerSecond ~/ 1024).toString(),
    );
    _concurrent = settings.concurrentTasks;
  }

  Future<void> _save() async {
    final limit = int.tryParse(_limit.text.trim());
    if (limit == null || limit < 0 || limit > 102400) {
      setState(() => _error = '请输入 0–102400 KiB/s，0 表示不限速');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final path = _directory.text.trim();
      await widget.service.saveSettings(
        DownloadSettings(
          directory: path.isEmpty ? null : path,
          concurrentTasks: _concurrent,
          limitBytesPerSecond: limit * 1024,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FileSystemException {
      if (mounted) setState(() => _error = '无法打开该目录，请检查磁盘、路径和写入权限');
    } catch (_) {
      if (mounted) setState(() => _error = '保存设置失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _directory.dispose();
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('下载设置'),
      scrollable: true,
      content: SizedBox(
        width: 475,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _directory,
              enabled: !_saving,
              decoration: InputDecoration(
                labelText: '下载目录',
                hintText: '留空使用默认目录',
                helperText: '仅影响新任务，已有下载继续使用原目录',
                suffixIcon: IconButton(
                  onPressed: _saving ? null : _directory.clear,
                  tooltip: '恢复默认目录',
                  icon: const Icon(Icons.restart_alt),
                ),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              value: _concurrent,
              decoration: const InputDecoration(
                labelText: '同时下载任务数',
                helperText: '降低上限时，进行中的任务会先完成',
              ),
              items: [
                for (var count = 1; count <= 8; count++)
                  DropdownMenuItem(value: count, child: Text('$count')),
              ],
              onChanged:
                  _saving
                      ? null
                      : (value) => setState(() => _concurrent = value ?? 2),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _limit,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '全部任务限速',
                suffixText: 'KiB/s',
                helperText: '0 表示不限速',
              ),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('保存'),
        ),
      ],
    ),
  );
}
