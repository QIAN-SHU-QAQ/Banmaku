import 'package:flutter/material.dart';

import '../../models/video_quality_settings.dart';

class VideoQualityControls extends StatelessWidget {
  const VideoQualityControls({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final VideoQualitySettings value;
  final ValueChanged<VideoQualitySettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('启用 GPU 超分'),
          subtitle: const Text('视频放大时增强画面，实际生效状态可在播放器中查看'),
          value: value.enabled,
          onChanged: (enabled) => onChanged(value.copyWith(enabled: enabled)),
        ),
        const SizedBox(height: 12),
        const Text('算法与性能'),
        const SizedBox(height: 8),
        for (final entry in const [
          (UpscalePreset.light, 'Anime4K CNN S · 较低负载'),
          (UpscalePreset.standard, 'ArtCNN C4F16 · 细节重建'),
          (UpscalePreset.restore, 'ArtCNN DS · 降噪与锐化'),
        ])
          RadioListTile<UpscalePreset>(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: entry.$1,
            groupValue: value.preset,
            title: Text(entry.$1.label),
            subtitle: Text(entry.$2),
            onChanged: (preset) => onChanged(value.copyWith(preset: preset)),
          ),
        const Divider(height: 28),
        DropdownButtonFormField<UpscaleResolution>(
          value: value.resolution,
          decoration: const InputDecoration(
            labelText: '渲染分辨率上限',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final mode in UpscaleResolution.values)
              DropdownMenuItem(value: mode, child: Text(mode.label)),
          ],
          onChanged: (mode) => onChanged(value.copyWith(resolution: mode)),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<double>(
          value: value.maxScale,
          decoration: const InputDecoration(
            labelText: '最大放大倍率',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 1.5, child: Text('1.5 倍 · 降低渲染负载')),
            DropdownMenuItem(value: 2.0, child: Text('2 倍 · 更多输出细节')),
          ],
          onChanged: (scale) => onChanged(value.copyWith(maxScale: scale)),
        ),
        const SizedBox(height: 10),
        Text(
          '输出受播放区域、分辨率上限和最大倍率共同限制，保持原始宽高比。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const Divider(height: 28),
        Row(
          children: [
            const Expanded(child: Text('额外锐化')),
            Text(
              '${(value.sharpen * 100).round()}%',
              style: TextStyle(color: colors.primary),
            ),
          ],
        ),
        Slider(
          value: value.sharpen,
          divisions: 20,
          label: '${(value.sharpen * 100).round()}%',
          onChanged: (sharp) => onChanged(value.copyWith(sharpen: sharp)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('减轻色带'),
          subtitle: const Text('平滑天空、暗部等渐变区域，增加 GPU 负载'),
          value: value.deband,
          onChanged: (enabled) => onChanged(value.copyWith(deband: enabled)),
        ),
      ],
    );
  }
}
