import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../providers/download_provider.dart';
import '../../../services/anibt_downloads.dart';

final aniBtDownloadsProvider = Provider<AniBtDownloads>((ref) {
  final service = AniBtDownloads();
  ref.onDispose(service.close);
  return service;
});

class AniBtDownloadButton extends ConsumerWidget {
  const AniBtDownloadButton({
    super.key,
    required this.subjectId,
    required this.title,
  });

  final int subjectId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton.icon(
    icon: const Icon(Icons.download_rounded),
    label: const Text('高清下载'),
    onPressed: () {
      final service = ref.read(aniBtDownloadsProvider);
      final download = ref.read(downloadServiceProvider);
      showDialog<void>(
        context: context,
        builder:
            (_) => _AniBtDialog(
              title: title,
              load: () => service.find(subjectId),
              saveTorrent:
                  (release) async => service.saveTorrent(
                    release.id,
                    await download.effectiveDirectory(),
                  ),
            ),
      );
    },
  );
}

class _AniBtDialog extends StatefulWidget {
  const _AniBtDialog({
    required this.title,
    required this.load,
    required this.saveTorrent,
  });

  final String title;
  final Future<List<AniBtRelease>> Function() load;
  final Future<File> Function(AniBtRelease) saveTorrent;

  @override
  State<_AniBtDialog> createState() => _AniBtDialogState();
}

class _AniBtDialogState extends State<_AniBtDialog> {
  late Future<List<AniBtRelease>> _results;
  String? _busy;
  String? _error;
  File? _saved;

  @override
  void initState() {
    super.initState();
    _results = widget.load();
  }

  Future<void> _save(AniBtRelease release) async {
    setState(() {
      _busy = release.id;
      _error = null;
      _saved = null;
    });
    try {
      final file = await widget.saveTorrent(release);
      if (mounted) setState(() => _saved = file);
    } on Exception {
      if (mounted) {
        setState(() => _error = '保存种子失败，请检查网络与下载目录后重试。');
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _open(Uri uri, String failure) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on Exception {
      // Treat missing shell handlers and platform failures alike.
    }
    if (mounted) setState(() => _error = failure);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('AniBT 高清下载'),
    content: SizedBox(
      width: 590,
      height: 405,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text(
            '近期发布按分辨率排序。种子保存在下载目录中的 AniBT 文件夹。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Expanded(
            child: FutureBuilder<List<AniBtRelease>>(
              future: _results,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(() => _results = widget.load()),
                      child: const Text('AniBT 查询失败，点击重试'),
                    ),
                  );
                }
                final releases = snapshot.requireData;
                if (releases.isEmpty) {
                  return const Center(child: Text('AniBT 暂无这部作品的可下载资源'));
                }
                return ListView.separated(
                  itemCount: releases.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, index) => _releaseTile(releases[index]),
                );
              },
            ),
          ),
          if (_saved case final file?)
            Row(
              children: [
                const Expanded(child: Text('种子已保存，可导入 BT 客户端。')),
                TextButton(
                  onPressed: () => _open(file.parent.uri, '无法打开下载目录。'),
                  child: const Text('打开目录'),
                ),
              ],
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );

  Widget _releaseTile(AniBtRelease release) {
    final details = [
      release.resolution,
      release.episode,
      release.group,
      release.format,
      if (release.languages.isNotEmpty) release.languages.join('/'),
      if (release.size case final size? when size > 0)
        size >= 1 << 30
            ? '${(size / (1 << 30)).toStringAsFixed(1)} GiB'
            : '${(size / (1 << 20)).toStringAsFixed(0)} MiB',
    ].whereType<String>().join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(release.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (release.torrent != null)
            TextButton(
              onPressed: _busy == null ? () => _save(release) : null,
              child: Text(_busy == release.id ? '正在保存' : '保存种子'),
            ),
          if (release.magnet case final magnet?)
            TextButton(
              onPressed:
                  _busy == null
                      ? () => _open(magnet, '无法打开磁力链接，请检查系统关联或保存种子。')
                      : null,
              child: const Text('打开磁力'),
            ),
        ],
      ),
    );
  }
}
