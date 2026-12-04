import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/theme.dart';
import '../services/database_service.dart';

/// 全局主题模式：跟随系统 / 浅色 / 深色，选择持久化到 DatabaseService。
class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier() : super(_fromInt(DatabaseService().getThemeMode()));

  static ThemeMode _fromInt(int value) {
    switch (value) {
      case 1:
        return ThemeMode.light;
      case 2:
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  static int _toInt(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 1;
      case ThemeMode.dark:
        return 2;
      case ThemeMode.system:
        return 0;
    }
  }

  Future<void> setMode(ThemeMode mode) async {
    state = mode;
    await DatabaseService().setThemeMode(_toInt(mode));
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, ThemeMode>(
  (ref) => ThemeModeNotifier(),
);

enum ThemeAccent {
  violet('紫藤', AppTheme.seedColor),
  ocean('海蓝', Color(0xFF245D97)),
  jade('青竹', Color(0xFF187166)),
  rose('玫瑰', Color(0xFF9C3D67)),
  amber('暖橙', Color(0xFF94511E));

  const ThemeAccent(this.label, this.color);
  final String label;
  final Color color;
}

typedef ThemeAppearance = ({ThemeAccent accent, bool playerAlwaysDark});

class ThemeAppearanceNotifier extends StateNotifier<ThemeAppearance> {
  ThemeAppearanceNotifier()
    : super((accent: ThemeAccent.violet, playerAlwaysDark: true)) {
    unawaited(_load());
  }

  static const _accentKey = 'accent_color_v1';
  static const _playerDarkKey = 'player_always_dark_v1';
  bool _accentEdited = false;
  bool _playerDarkEdited = false;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final name = prefs.getString(_accentKey);
    final accent =
        ThemeAccent.values.where((accent) => accent.name == name).firstOrNull;
    state = (
      accent: _accentEdited ? state.accent : accent ?? ThemeAccent.violet,
      playerAlwaysDark:
          _playerDarkEdited
              ? state.playerAlwaysDark
              : prefs.getBool(_playerDarkKey) ?? true,
    );
  }

  Future<void> setAccent(ThemeAccent accent) async {
    _accentEdited = true;
    state = (accent: accent, playerAlwaysDark: state.playerAlwaysDark);
    await (await SharedPreferences.getInstance()).setString(
      _accentKey,
      accent.name,
    );
  }

  Future<void> setPlayerAlwaysDark(bool enabled) async {
    _playerDarkEdited = true;
    state = (accent: state.accent, playerAlwaysDark: enabled);
    await (await SharedPreferences.getInstance()).setBool(
      _playerDarkKey,
      enabled,
    );
  }
}

final themeAppearanceProvider =
    StateNotifierProvider<ThemeAppearanceNotifier, ThemeAppearance>(
      (ref) => ThemeAppearanceNotifier(),
    );
