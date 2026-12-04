import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/services/scraper/source_config.dart';

void main() {
  test('内置默认源包含新增的三家片源', () {
    final configs = SourceConfig.defaults();
    expect(configs.map((source) => source.id), [
      'lziapi',
      '360zy',
      'modu',
      'feifan',
      'baofeng',
    ]);
    expect(configs.every((c) => c.enabled), isTrue);
    expect(configs.first.baseUrl, contains('/api.php/provide/vod'));
  });

  test('补回默认源保留同地址自定义源及其开关', () {
    const existing = SourceConfig(
      id: 'custom_feifan',
      name: '我的非凡',
      baseUrl: 'https://api.ffzyapi.com/api.php/provide/vod',
      enabled: false,
    );
    final result = SourceConfig.withMissingDefaults([existing]);
    expect(result.length, SourceConfig.defaults().length);
    expect(result.first, same(existing));
    expect(result.any((source) => source.id == 'feifan'), isFalse);
  });

  test('JSON 序列化可往返', () {
    const source = SourceConfig(
      id: 'custom_1',
      name: '测试源',
      baseUrl: 'https://example.com/api.php/provide/vod/',
      enabled: false,
    );
    final restored = SourceConfig.fromJson(source.toJson());
    expect(restored.id, 'custom_1');
    expect(restored.name, '测试源');
    expect(restored.baseUrl, 'https://example.com/api.php/provide/vod/');
    expect(restored.enabled, isFalse);
  });

  test('copyWith 只修改指定字段', () {
    final source = SourceConfig.defaults().first;
    final disabled = source.copyWith(enabled: false);
    expect(disabled.enabled, isFalse);
    expect(disabled.id, source.id);
    expect(disabled.name, source.name);
    expect(disabled.baseUrl, source.baseUrl);
  });
}
