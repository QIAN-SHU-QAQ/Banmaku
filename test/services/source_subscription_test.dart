import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:banmaku/services/database_service.dart';
import 'package:banmaku/services/source_subscription.dart';
import 'package:banmaku/services/scraper/source_config.dart';

Map<String, Object> manifest(int version, List<Map<String, Object>> sources) =>
    {
      'schemaVersion': 1,
      'id': 'sample',
      'version': version,
      'sources': sources,
    };
Map<String, Object> entry(String id, {String? url}) => {
  'id': id,
  'name': id,
  'baseUrl': url ?? 'https://$id.test/api.php',
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'manifest validates schema, HTTPS, IDs, duplicates and source count',
    () {
      final valid = SourceManifest.fromJson(manifest(1, [entry('one')]));
      expect(valid.sources.single.id, 'subscription_sample__one');
      for (final invalid in [
        {
          ...manifest(1, [entry('one')]),
          'schemaVersion': 2,
        },
        manifest(0, [entry('one')]),
        manifest(1, [entry('one', url: 'http://one.test/api.php')]),
        manifest(1, [entry('one'), entry('one')]),
        manifest(1, [entry('invalid:id')]),
      ]) {
        expect(() => SourceManifest.fromJson(invalid), throwsFormatException);
      }
    },
  );
  test(
    'upgrade preserves user enable flags and retains missing managed identities disabled',
    () {
      final previous = SourceManifest.fromJson(
        manifest(1, [entry('one'), entry('gone')]),
      );
      final next = SourceManifest.fromJson(
        manifest(2, [
          entry('one', url: 'https://new.test/api.php'),
          entry('new'),
        ]),
      );
      const custom = SourceConfig(
        id: 'custom_1',
        name: 'custom',
        baseUrl: 'https://custom.test',
      );
      final merged = next.merge([
        custom,
        previous.sources[0].copyWith(enabled: false),
        previous.sources[1],
      ], managedIds: previous.sources.map((s) => s.id).toSet());
      expect(merged.first, same(custom));
      expect(
        merged.singleWhere((s) => s.id.endsWith('__one')).enabled,
        isFalse,
      );
      expect(
        merged.singleWhere((s) => s.id.endsWith('__one')).baseUrl,
        'https://new.test/api.php',
      );
      expect(
        merged.singleWhere((s) => s.id.endsWith('__gone')).enabled,
        isFalse,
      );
      expect(merged.singleWhere((s) => s.id.endsWith('__new')).enabled, isTrue);
    },
  );
  test('unowned ID collision cannot overwrite a custom source', () {
    final next = SourceManifest.fromJson(manifest(1, [entry('one')]));
    expect(
      () => next.merge([
        const SourceConfig(
          id: 'subscription_sample__one',
          name: 'mine',
          baseUrl: 'https://custom.test',
        ),
      ], managedIds: {}),
      throwsFormatException,
    );
  });
  test(
    'failed or downgraded refresh preserves last good manifest and sources',
    () async {
      SharedPreferences.setMockInitialValues({});
      final db = DatabaseService()..resetForTest();
      await db.init();
      var response = jsonEncode(manifest(2, [entry('one')]));
      final service = SourceSubscription(fetchText: (_, _) async => response);
      addTearDown(service.dispose);
      await service.refresh('https://subscription.test/sources.json');
      final before = jsonEncode(
        db.getSources().map((s) => s.toJson()).toList(),
      );
      for (final bad in [
        jsonEncode(manifest(1, [entry('one')])),
        '{broken',
        jsonEncode(manifest(3, [entry('bad', url: 'http://bad.test')])),
      ]) {
        response = bad;
        await expectLater(
          service.refresh('https://subscription.test/sources.json'),
          throwsException,
        );
        expect((await service.load()).manifest!.version, 2);
        expect(
          jsonEncode(db.getSources().map((s) => s.toJson()).toList()),
          before,
        );
      }
    },
  );

  test('进程中断后的订阅日志恢复两个配置，再次编辑不被旧日志覆盖', () async {
    final sources = jsonEncode([
      const SourceConfig(
        id: 'subscription_sample__one',
        name: '源',
        baseUrl: 'https://one.test/api.php',
      ).toJson(),
    ]);
    final metadata = jsonEncode({'schemaVersion': 1, 'version': 1});
    SharedPreferences.setMockInitialValues({
      'source_subscription_pending_v1': jsonEncode({
        'sources': sources,
        'metadata': metadata,
      }),
    });
    final db = DatabaseService()..resetForTest();
    await db.init();
    await db.recoverSourceSubscription();
    expect(db.getSources().single.id, 'subscription_sample__one');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('source_subscription_v1'), metadata);
    expect(prefs.containsKey('source_subscription_pending_v1'), isFalse);
    await db.saveSources([db.getSources().single.copyWith(enabled: false)]);
    await db.recoverSourceSubscription();
    expect(db.getSources().single.enabled, isFalse);
  });

  test('更新地址可迁移到相同版本的镜像', () async {
    SharedPreferences.setMockInitialValues({});
    final db = DatabaseService()..resetForTest();
    await db.init();
    final service = SourceSubscription(
      fetchText: (_, _) async => jsonEncode(manifest(1, [entry('one')])),
    );
    addTearDown(service.dispose);
    await service.refresh('https://first.test/sources.json');
    await service.refresh('https://second.test/sources.json');
    expect((await service.load()).url, 'https://second.test/sources.json');
  });

  test('取消更新后晚返回不修改当前片源', () async {
    SharedPreferences.setMockInitialValues({});
    final db = DatabaseService()..resetForTest();
    await db.init();
    final before = jsonEncode(
      db.getSources().map((source) => source.toJson()).toList(),
    );
    final pending = Completer<String>();
    final service = SourceSubscription(fetchText: (_, _) => pending.future);
    addTearDown(service.dispose);
    final request = service.refresh('https://subscription.test/sources.json');
    final checked = expectLater(request, throwsStateError);
    service.cancelPending();
    pending.complete(jsonEncode(manifest(1, [entry('late')])));
    await checked;
    expect(
      jsonEncode(db.getSources().map((source) => source.toJson()).toList()),
      before,
    );
  });
}
