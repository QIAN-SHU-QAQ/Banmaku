import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/video_quality_settings.dart';
import '../../providers/video_quality_provider.dart';
import 'video_quality_controls.dart';

class VideoQualitySettingsPanel extends ConsumerWidget {
  const VideoQualitySettingsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(videoQualityProvider);
    Future<void> save(VideoQualitySettings value) async {
      try {
        await ref.read(videoQualityProvider.notifier).save(value);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('画质设置保存失败，请重试')));
        }
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '新打开的播放器使用以下默认值。播放中的临时调整可在画质面板保存为默认。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          VideoQualityControls(value: settings, onChanged: save),
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('播放时打开「画质增强」，可查看实际显卡、算法、输入与输出分辨率、GPU 计时和失败原因，并重新验证渲染。'),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => save(const VideoQualitySettings()),
              child: const Text('恢复默认画质设置'),
            ),
          ),
        ],
      ),
    );
  }
}
