import 'package:banmaku/core/window/window_size.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('first launch uses 90% of the available desktop area', () {
    final window = DesktopWindowSize.forDisplay(const Size(1920, 1040));
    expect(window.initial, const Size(1728, 936));
  });

  test('a remembered window fits within a smaller work area', () {
    final window = DesktopWindowSize.forDisplay(
      const Size(1024, 700),
      remembered: const Size(1729, 1054),
    );
    expect(window.initial, const Size(1024, 700));
    expect(window.minimum.width, lessThan(window.initial.width));
    expect(window.minimum.height, lessThan(window.initial.height));
  });
}
