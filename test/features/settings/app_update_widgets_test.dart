import 'dart:async';

import 'package:banmaku/features/settings/app_update_widgets.dart';
import 'package:banmaku/services/app_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('候选版无更新时不被称为最新正式版', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(
            AppUpdateService(
              readInstalledVersion: () => '1.1.0-local.16+19',
              loadLatestRelease: () async => {'tag_name': 'v1.0.0'},
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AppUpdateTile())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('未发现更新的正式版'), findsOneWidget);
    expect(find.text('当前已是最新正式版'), findsNothing);
  });

  testWidgets('启动和手动更新检查同时完成时只打开一个提示', (tester) async {
    final response = Completer<Object?>();
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(
            AppUpdateService(
              readInstalledVersion: () => '1.0.0',
              loadLatestRelease: () => response.future,
            ),
          ),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          builder:
              (_, child) =>
                  AppUpdatePrompt(navigatorKey: navigatorKey, child: child!),
          home: const Scaffold(body: AppUpdateTile()),
        ),
      ),
    );

    await tester.tap(find.text('检查更新'));
    response.complete({'tag_name': 'v1.1.0', 'body': '支持在当前窗口播放'});
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.1.0'), findsOneWidget);
    expect(find.text('支持在当前窗口播放'), findsOneWidget);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.1.0'), findsNothing);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.1.0'), findsOneWidget);
  });

  testWidgets('启动网络异常安静回退并可手动重试', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    var count = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(
            AppUpdateService(
              readInstalledVersion: () => '1.0.0',
              loadLatestRelease: () async {
                count++;
                throw const FormatException('网络请求失败');
              },
            ),
          ),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          builder:
              (_, child) =>
                  AppUpdatePrompt(navigatorKey: navigatorKey, child: child!),
          home: const Scaffold(body: AppUpdateTile()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('检查更新失败，请稍后重试'), findsNothing);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(count, 2);
    expect(find.text('检查更新失败，请稍后重试'), findsOneWidget);
  });
}
