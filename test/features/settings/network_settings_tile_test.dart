import 'package:banmaku/features/settings/network_settings_tile.dart';
import 'package:banmaku/services/catalog_service_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CatalogServiceSettings.current.value = const CatalogServiceSettings();
  });
  testWidgets(
    'service settings validate addresses and save compatible origins',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: NetworkSettingsTile())),
        ),
      );
      await tester.tap(find.text('网络连接'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('作品与图片服务'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'https://u:secret@catalog.test',
      );
      await tester.tap(find.text('保存').last);
      await tester.pumpAndSettle();
      expect(find.text('请输入不含路径或凭据的 HTTPS 服务地址'), findsOneWidget);
      expect(CatalogServiceSettings.current.value.customApiOrigin, isNull);
      await tester.enterText(
        find.byType(TextFormField).first,
        'https://catalog.test',
      );
      await tester.enterText(
        find.byType(TextFormField).last,
        'https://images.test',
      );
      await tester.tap(find.text('保存').last);
      await tester.pumpAndSettle();
      expect(
        CatalogServiceSettings.current.value.customApiOrigin,
        'https://catalog.test',
      );
      expect(
        CatalogServiceSettings.current.value.customImageOrigin,
        'https://images.test',
      );
    },
  );
}
