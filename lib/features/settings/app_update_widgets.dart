import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_update.dart';

final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(),
);

/// Runs one background check after the desktop application opens.
class AppUpdatePrompt extends ConsumerStatefulWidget {
  const AppUpdatePrompt({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<AppUpdatePrompt> createState() => _AppUpdatePromptState();
}

class _AppUpdatePromptState extends ConsumerState<AppUpdatePrompt> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_check());
    });
  }

  Future<void> _check() async {
    final service = ref.read(appUpdateServiceProvider);
    final AppUpdate? update;
    try {
      update = await service.check();
    } on Exception {
      // Network errors on startup must not interrupt the main window.
      return;
    }
    if (!mounted) return;
    final navigatorContext = widget.navigatorKey.currentContext;
    final candidate = update;
    if (navigatorContext == null ||
        !navigatorContext.mounted ||
        candidate == null ||
        !service.markPromptShown(candidate.tag)) {
      return;
    }
    await service.showPrompt(() => _showUpdate(navigatorContext, candidate));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class AppUpdateTile extends ConsumerStatefulWidget {
  const AppUpdateTile({super.key});

  @override
  ConsumerState<AppUpdateTile> createState() => _AppUpdateTileState();
}

class _AppUpdateTileState extends ConsumerState<AppUpdateTile> {
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    final service = ref.read(appUpdateServiceProvider);
    try {
      final update = await service.check();
      if (!mounted) return;
      if (update == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未发现更新的正式版')));
      } else {
        service.markPromptShown(update.tag);
        await service.showPrompt(() => _showUpdate(context, update));
      }
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('检查更新失败，请稍后重试')));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = ref.watch(appUpdateServiceProvider).installedVersion;
    return ListTile(
      leading: const Icon(Icons.update),
      title: const Text('检查更新'),
      subtitle: Text(
        _checking ? '正在检查…' : (version == null ? '查询最新正式版' : '当前版本 $version'),
      ),
      onTap: _checking ? null : _check,
    );
  }
}

Future<void> _showUpdate(BuildContext context, AppUpdate update) async {
  final notes = update.notes;
  final summary = notes.length <= 1800 ? notes : '${notes.substring(0, 1800)}…';
  final target = await showDialog<Uri>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: Text('发现新版本 ${update.version}'),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Text(summary.isEmpty ? '可在发布页面查看更新内容。' : summary),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('稍后'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, update.releasePage),
              child: const Text('查看详情'),
            ),
            if (update.installer case final installer?)
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, installer),
                child: const Text('下载更新'),
              ),
          ],
        ),
  );
  if (target == null || !context.mounted) return;

  try {
    if (await launchUrl(target, mode: LaunchMode.externalApplication)) return;
  } on Exception {
    // Show the same message when the browser is unavailable.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('无法打开下载地址，请在浏览器访问 Banmaku 发布页')));
}
