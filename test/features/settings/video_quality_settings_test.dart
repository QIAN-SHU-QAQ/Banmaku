import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:banmaku/features/player/video_upscale.dart';
import 'package:banmaku/providers/video_quality_provider.dart';
import 'package:banmaku/services/database_service.dart';
import 'package:banmaku/features/settings/video_quality_settings_panel.dart';

void main() {
  setUp(() => DatabaseService().resetForTest());
  tearDown(() => DatabaseService().resetForTest());
  test('quality defaults persist after recreating their notifier', () async {
    SharedPreferences.setMockInitialValues({});
    await DatabaseService().init();
    final notifier = VideoQualityNotifier();
    await notifier.save(
      const VideoQualitySettings(
        enabled: true,
        preset: UpscalePreset.light,
        resolution: UpscaleResolution.fullHd,
        maxScale: 1.5,
        sharpen: .4,
        deband: true,
      ),
    );
    final reopened = VideoQualityNotifier();
    expect(reopened.state.toJson(), notifier.state.toJson());
    notifier.dispose();
    reopened.dispose();
  });

  test('invalid settings recover to supported choices', () {
    final value = VideoQualitySettings.fromJson({
      'preset': 'future-algorithm',
      'resolution': '16k',
      'maxScale': 1.7,
      'sharpen': double.nan,
    });
    expect(value.preset, UpscalePreset.standard);
    expect(value.resolution, UpscaleResolution.automatic);
    expect(value.maxScale, 2);
    expect(value.sharpen, 0);
  });

  test('selected output limit and scale reach the render sizing path', () {
    const video = VideoParams(w: 1280, h: 720, dw: 1280, dh: 720);
    expect(
      upscaleOutputSize(
        UpscalePreset.standard,
        video,
        const Size(4000, 2400),
        settings: const VideoQualitySettings(
          resolution: UpscaleResolution.fullHd,
        ),
      ),
      const Size(1920, 1080),
    );
    expect(
      upscaleOutputSize(
        UpscalePreset.standard,
        video,
        const Size(4000, 2400),
        settings: const VideoQualitySettings(maxScale: 1.5),
      ),
      const Size(1920, 1080),
    );
  });

  testWidgets(
    'settings enable and select an algorithm through the shared controls',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await DatabaseService().init();
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: VideoQualitySettingsPanel()),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(SwitchListTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('轻量超分'));
      await tester.pumpAndSettle();
      expect(container.read(videoQualityProvider).enabled, isTrue);
      expect(container.read(videoQualityProvider).preset, UpscalePreset.light);
      expect(VideoQualityNotifier().state.preset, UpscalePreset.light);
      expect(tester.takeException(), isNull);
    },
  );
}
