import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/video_quality_provider.dart';
import '../../settings/video_quality_controls.dart';

import '../video_upscale.dart';

class VideoUpscaleDialog extends ConsumerWidget {
  const VideoUpscaleDialog({super.key, required this.upscale});

  final VideoUpscale upscale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListenableBuilder(
      listenable: upscale,
      builder: (context, child) {
        final theme = Theme.of(context);
        final status = switch (upscale.status) {
          UpscaleStatus.original => '正在播放原画',
          UpscaleStatus.waiting => '等待视频画面',
          UpscaleStatus.paused => '恢复播放后验证 GPU 渲染',
          UpscaleStatus.small => '放大幅度未达到超分条件，当前使用原画',
          UpscaleStatus.unsupported => '当前渲染器未通过硬件检测，已使用原画',
          UpscaleStatus.sampling => '正在验证 GPU 渲染，请保持播放',
          UpscaleStatus.active => 'GPU 超分已生效',
          UpscaleStatus.failed => '未能确认超分生效，已恢复原画',
        };
        final details = [
          if (upscale.preset != UpscalePreset.original)
            '算法  ${upscale.preset.shader}',
          if (upscale.inputSize case final size?) '视频  ${_format(size)}',
          if (upscale.outputSize case final size?) '渲染输出  ${_format(size)}',
          if (upscale.renderer case final renderer?) '渲染器  $renderer',
          if (upscale.passAverageUs case final us?) '超分输出阶段  ${us / 1000} ms',
          '锐化设定  ${(upscale.settings.sharpen * 100).round()}%',
          '色带处理设定  ${upscale.settings.deband ? '开启' : '关闭'}',
          if (upscale.failureReason case final reason?) '失败原因  $reason',
        ];
        return AlertDialog(
          title: const Text('画质增强'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(status, style: theme.textTheme.titleSmall),
                  if (upscale.settings.enabled)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => upscale.configure(upscale.settings),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('重新验证 GPU'),
                      ),
                    ),
                  if (details.isNotEmpty) const SizedBox(height: 10),
                  for (final detail in details)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(detail, style: theme.textTheme.bodySmall),
                    ),
                  const Divider(height: 28),
                  VideoQualityControls(
                    value: upscale.settings,
                    onChanged: upscale.configure,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                try {
                  await ref
                      .read(videoQualityProvider.notifier)
                      .save(upscale.settings);
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('已保存为默认画质设置')));
                  }
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
                  }
                }
              },
              child: const Text('保存为默认'),
            ),
            TextButton(
              onPressed: () => upscale.select(UpscalePreset.original),
              child: const Text('还原原画'),
            ),
            TextButton(
              onPressed:
                  () => Clipboard.setData(
                    ClipboardData(text: [status, ...details].join('\n')),
                  ),
              child: const Text('复制诊断'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  String _format(Size size) => '${size.width.toInt()} × ${size.height.toInt()}';
}
