import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DesktopWindowSize {
  const DesktopWindowSize(this.initial, this.minimum);

  static const _key = 'desktop_window_size_v1';
  static const fallback = Size(1440, 900);

  final Size initial;
  final Size minimum;

  factory DesktopWindowSize.forDisplay(Size workArea, {Size? remembered}) {
    final preferred = Size(
      (workArea.width * .9).floorToDouble(),
      (workArea.height * .9).floorToDouble(),
    );
    final minimum = Size(
      math.min(1120, preferred.width),
      math.min(650, preferred.height),
    );
    final size = remembered ?? preferred;
    return DesktopWindowSize(
      Size(
        size.width.clamp(minimum.width, workArea.width),
        size.height.clamp(minimum.height, workArea.height),
      ),
      minimum,
    );
  }

  static Future<DesktopWindowSize> load() async {
    Size? workArea;
    try {
      final display = await screenRetriever.getPrimaryDisplay();
      workArea = display.visibleSize ?? display.size;
    } catch (error) {
      debugPrint('获取屏幕可用范围失败: $error');
    }
    final prefs = await SharedPreferences.getInstance();
    final parts = prefs.getStringList(_key);
    final width = parts?.length == 2 ? double.tryParse(parts![0]) : null;
    final height = parts?.length == 2 ? double.tryParse(parts![1]) : null;
    final remembered =
        width != null &&
                height != null &&
                width.isFinite &&
                height.isFinite &&
                width > 0 &&
                height > 0
            ? Size(width, height)
            : null;
    if (workArea == null || workArea.isEmpty) {
      return const DesktopWindowSize(fallback, Size(1120, 650));
    }
    return DesktopWindowSize.forDisplay(workArea, remembered: remembered);
  }

  static Future<void> remember(Size value) async {
    if (value.isEmpty || !value.isFinite) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [
      value.width.toString(),
      value.height.toString(),
    ]);
  }
}
