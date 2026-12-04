import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:banmaku/features/player/video_upscale.dart';

void main() {
  const video = VideoParams(w: 640, h: 360, dw: 640, dh: 360, rotate: 0);

  test('limits the output to the fitted viewport and at most double size', () {
    expect(
      upscaleOutputSize(UpscalePreset.standard, video, const Size(960, 700)),
      const Size(960, 540),
    );
    expect(
      upscaleOutputSize(UpscalePreset.standard, video, const Size(2400, 1400)),
      const Size(1280, 720),
    );
    expect(
      upscaleOutputSize(UpscalePreset.standard, video, const Size(805, 600)),
      isNull,
    );
    expect(
      upscaleOutputSize(UpscalePreset.light, video, const Size(805, 600)),
      const Size(805, 452),
    );
    expect(upscaleOutputSize(UpscalePreset.standard, video, Size.zero), isNull);
    expect(
      upscaleOutputSize(UpscalePreset.original, video, const Size(960, 700)),
      isNull,
    );
  });

  test('respects rotation and the render size limit', () {
    const rotated = VideoParams(w: 640, h: 360, dw: 640, dh: 360, rotate: 90);
    expect(
      upscaleOutputSize(UpscalePreset.standard, rotated, const Size(600, 960)),
      const Size(540, 960),
    );
    const large = VideoParams(w: 1920, h: 1080, dw: 1920, dh: 1080);
    expect(
      upscaleOutputSize(UpscalePreset.standard, large, const Size(5000, 3000)),
      const Size(2560, 1440),
    );
  });

  test(
    'requires the selected ArtCNN output pass and a positive GPU timing',
    () {
      const prefix = "pass 'user shader: ArtCNN C4F16 YCbCr";
      const end = "(rgb)': last 12us avg 14us peak 45us";
      const output = "$prefix (Pixel-Shuffle) $end";
      expect(upscalePassTiming(UpscalePreset.standard, output), 14);
      expect(upscalePassTiming(UpscalePreset.restore, output), isNull);
      expect(
        upscalePassTiming(UpscalePreset.standard, "$prefix (Conv-6) $end"),
        isNull,
      );
      expect(
        upscalePassTiming(
          UpscalePreset.standard,
          output.replaceAll('14us', '0us'),
        ),
        isNull,
      );
    },
  );

  test('requires the Anime4K output stage for the light preset', () {
    const line =
        "pass 'user shader: Anime4K-v3.2-Upscale-CNN-x2-(S)-Depth-to-Space (rgb)': last 18us avg 19us peak 20us";
    expect(upscalePassTiming(UpscalePreset.light, line), 19);
    expect(upscalePassTiming(UpscalePreset.standard, line), isNull);
  });

  test('requires a hardware Windows GL renderer', () {
    expect(
      isHardwareUpscaleRenderer('ANGLE (Intel, Intel Direct3D11)'),
      isTrue,
    );
    expect(isHardwareUpscaleRenderer('ANGLE (AMD, AMD Direct3D11)'), isTrue);
    expect(
      isHardwareUpscaleRenderer('ANGLE (NVIDIA, NVIDIA Direct3D11)'),
      isTrue,
    );
    expect(
      isHardwareUpscaleRenderer(
        'ANGLE (Microsoft, Microsoft Basic Render Driver Direct3D11)',
      ),
      isFalse,
    );
    expect(isHardwareUpscaleRenderer('Google SwiftShader'), isFalse);
  });
}
