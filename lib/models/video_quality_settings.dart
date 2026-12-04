enum UpscalePreset {
  original('原画', '', '', '', 1),
  light(
    '轻量超分',
    'Anime4K_Upscale_CNN_x2_S.glsl',
    'Anime4K CNN ×2 (S)',
    'Anime4K-v3.2-Upscale-CNN-x2-(S)-Depth-to-Space',
    1.2,
  ),
  standard(
    '标准超分',
    'ArtCNN_C4F16_YCbCr.glsl',
    'ArtCNN C4F16 YCbCr',
    'ArtCNN C4F16 YCbCr (Pixel-Shuffle)',
    1.3,
  ),
  restore(
    '模糊修复',
    'ArtCNN_C4F16_DS_YCbCr.glsl',
    'ArtCNN C4F16 DS YCbCr',
    'ArtCNN C4F16 DS YCbCr (Pixel-Shuffle)',
    1.3,
  );

  const UpscalePreset(
    this.label,
    this.asset,
    this.shader,
    this.outputPass,
    this.minimumScale,
  );

  final String label;
  final String asset;
  final String shader;
  final String outputPass;
  final double minimumScale;
}

enum UpscaleResolution {
  automatic('适配播放区域', 1440),
  fullHd('最高 1080p', 1080),
  qhd('最高 1440p', 1440),
  ultraHd('最高 2160p', 2160);

  const UpscaleResolution(this.label, this.height);
  final String label;
  final int height;
}

class VideoQualitySettings {
  const VideoQualitySettings({
    this.enabled = false,
    this.preset = UpscalePreset.standard,
    this.resolution = UpscaleResolution.automatic,
    this.maxScale = 2,
    this.sharpen = 0,
    this.deband = false,
  });

  final bool enabled;
  final UpscalePreset preset;
  final UpscaleResolution resolution;
  final double maxScale;
  final double sharpen;
  final bool deband;

  VideoQualitySettings copyWith({
    bool? enabled,
    UpscalePreset? preset,
    UpscaleResolution? resolution,
    double? maxScale,
    double? sharpen,
    bool? deband,
  }) => VideoQualitySettings(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    resolution: resolution ?? this.resolution,
    maxScale: maxScale ?? this.maxScale,
    sharpen: sharpen ?? this.sharpen,
    deband: deband ?? this.deband,
  );

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'preset': preset.name,
    'resolution': resolution.name,
    'maxScale': maxScale,
    'sharpen': sharpen,
    'deband': deband,
  };

  factory VideoQualitySettings.fromJson(Map<String, dynamic> json) {
    final preset =
        UpscalePreset.values.where((v) => v.name == json['preset']).firstOrNull;
    final resolution =
        UpscaleResolution.values
            .where((v) => v.name == json['resolution'])
            .firstOrNull;
    final scale = json['maxScale'];
    final sharp = json['sharpen'];
    return VideoQualitySettings(
      enabled: json['enabled'] == true,
      preset:
          preset == null || preset == UpscalePreset.original
              ? UpscalePreset.standard
              : preset,
      resolution: resolution ?? UpscaleResolution.automatic,
      maxScale: scale == 1.5 ? 1.5 : 2,
      sharpen:
          sharp is num && sharp.isFinite ? sharp.toDouble().clamp(0, 1) : 0,
      deband: json['deband'] == true,
    );
  }
}
