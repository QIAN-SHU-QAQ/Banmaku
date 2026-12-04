import 'package:banmaku/services/app_update.dart';
import 'package:flutter_test/flutter_test.dart';

const _tag = 'v1.10.0';
const _releasePage =
    'https://github.com/QIAN-SHU-QAQ/Banmaku/releases/tag/v1.10.0';
const _installer =
    'https://github.com/QIAN-SHU-QAQ/Banmaku/releases/download/v1.10.0/Banmaku-1.10.0-windows-x64-portable.exe';

Map<String, Object?> release({
  String tag = _tag,
  bool draft = false,
  bool prerelease = false,
  String installer = _installer,
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'body': '修复本地播放',
  'assets': [
    {
      'name': 'Banmaku-1.10.0-windows-x64-portable.exe',
      'browser_download_url': installer,
    },
  ],
};

void main() {
  AppUpdateService service(String current, Map<String, Object?> payload) =>
      AppUpdateService(
        readInstalledVersion: () => current,
        loadLatestRelease: () async => payload,
      );

  test('版本号按数值比较并提供官方安装包', () async {
    final update = await service('1.9.1+5', release()).check();

    expect(update?.version, '1.10.0');
    expect(update?.notes, '修复本地播放');
    expect(update?.releasePage.toString(), _releasePage);
    expect(update?.installer?.toString(), _installer);
  });

  test('构建编号不同也不会提示重复安装同一正式版', () async {
    expect(await service('1.10.0+9', release()).check(), isNull);
    expect(await service('2.0.0', release()).check(), isNull);
  });

  test('同一版本的预览版可更新到正式版', () async {
    expect(await service('1.10.0-preview.3+3', release()).check(), isNotNull);
  });

  test('过滤草稿、预览版和非官方的安装包地址', () async {
    expect(await service('1.0.0', release(draft: true)).check(), isNull);
    expect(await service('1.0.0', release(prerelease: true)).check(), isNull);
    expect(
      await service('1.0.0', release(tag: 'v1.10.0-preview.2')).check(),
      isNull,
    );
    final update =
        await service(
          '1.0.0',
          release(installer: 'https://example.test/install.exe'),
        ).check();
    expect(update?.installer, isNull);
    expect(update?.releasePage.toString(), _releasePage);
  });

  test('启动检查与手动检查合并请求，单个版本只自动提示一次', () async {
    var requests = 0;
    final updates = AppUpdateService(
      readInstalledVersion: () => '1.0.0',
      loadLatestRelease: () async {
        requests++;
        await Future<void>.delayed(Duration.zero);
        return release();
      },
    );
    final results = await Future.wait([updates.check(), updates.check()]);

    expect(requests, 1);
    expect(results[0], same(results[1]));
    expect(updates.markPromptShown(_tag), isTrue);
    expect(updates.markPromptShown(_tag), isFalse);
  });
}
