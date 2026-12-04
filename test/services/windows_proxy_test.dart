import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/core/network/windows_proxy.dart';

void main() {
  test('Windows HTTPS proxy also covers other sources and media hosts', () {
    const proxy = WindowsProxy('http=web.test:8080;https=secure.test:8081', '');
    expect(proxy.findProxy(Uri.https('api.bgm.tv')), 'PROXY secure.test:8081');
    expect(proxy.findProxy(Uri.https('lain.bgm.tv')), 'PROXY secure.test:8081');
    expect(
      proxy.findProxy(Uri.https('cj.lziapi.com')),
      'PROXY secure.test:8081',
    );
    expect(
      proxy.findProxy(Uri.https('example.test')),
      'PROXY secure.test:8081',
    );
  });

  test('Windows and environment proxy exceptions remain effective', () {
    const proxy = WindowsProxy('proxy.test:8080', '*.bgm.tv');
    expect(proxy.findProxy(Uri.https('api.bgm.tv')), 'DIRECT');
    expect(
      proxy.findProxy(
        Uri.https('api.bgm.tv'),
        environment: {'https_proxy': 'env.test:8081'},
      ),
      'PROXY env.test:8081',
    );
    expect(
      const WindowsProxy('proxy.test:8080', '').findProxy(
        Uri.https('lain.bgm.tv'),
        environment: {'no_proxy': 'lain.bgm.tv'},
      ),
      'DIRECT',
    );
  });

  test('application direct and manual modes are independent of Windows', () {
    final system = WindowsProxy('system.test:8080', '');
    final uri = Uri.https('media.test', '/episode.m3u8');
    expect(
      const PlaybackProxySettings(
        PlaybackProxyMode.direct,
      ).resolve(uri, system: system),
      'DIRECT',
    );
    final manual = PlaybackProxySettings.parseAddress('127.0.0.1:7890')!;
    final settings = PlaybackProxySettings(
      PlaybackProxyMode.manual,
      address: manual,
    );
    expect(settings.resolve(uri, system: system), 'PROXY 127.0.0.1:7890');
    expect(
      settings.resolve(Uri.http('127.0.0.1:5000'), system: system),
      'DIRECT',
    );
    expect(
      PlaybackProxySettings.parseAddress('socks5://server.test:1080'),
      isNull,
    );
  });

  test(
    'Bangumi-only mode routes official API and images through configured proxy',
    () {
      const split = PlaybackProxySettings(PlaybackProxyMode.bangumiOnly);
      const system = WindowsProxy('proxy.test:8080', '');
      const env = {'https_proxy': 'environment.test:8081'};
      for (final host in ['api.bgm.tv', 'lain.bgm.tv']) {
        expect(
          split.resolve(Uri.https(host), system: system),
          'PROXY proxy.test:8080',
        );
        expect(split.requiresDirectConnection(Uri.https(host)), isFalse);
      }
      for (final host in ['media.test', 'api.bgm.tv.example', '360zy.com']) {
        expect(
          split.resolve(Uri.https(host), system: system, environment: env),
          'DIRECT',
        );
        expect(split.requiresDirectConnection(Uri.https(host)), isTrue);
      }

      final manual = PlaybackProxySettings(
        PlaybackProxyMode.bangumiOnly,
        address: Uri.parse('http://127.0.0.1:7890'),
      );
      expect(
        manual.resolve(Uri.https('api.bgm.tv'), environment: env),
        'PROXY 127.0.0.1:7890',
      );
      expect(manual.resolve(Uri.https('media.test')), 'DIRECT');
      expect(split.resolve(Uri.https('api.bgm.tv')), 'DIRECT');
    },
  );
  test('first-run direct public routes preserve explicitly selected modes', () {
    final savedMode = PlaybackProxy.current;
    final savedExplicit = PlaybackProxy.hasExplicitSettings;
    addTearDown(() {
      PlaybackProxy.current = savedMode;
      PlaybackProxy.hasExplicitSettings = savedExplicit;
    });
    PlaybackProxy.current = PlaybackProxySettings(
      PlaybackProxyMode.manual,
      address: Uri.parse('http://127.0.0.1:7890'),
    );
    PlaybackProxy.hasExplicitSettings = false;
    for (final host in PlaybackProxy.publicCatalogHosts) {
      expect(PlaybackProxy.resolve(Uri.https(host)), 'DIRECT');
    }
    expect(
      PlaybackProxy.resolve(Uri.https('media.test')),
      'PROXY 127.0.0.1:7890',
    );
    PlaybackProxy.hasExplicitSettings = true;
    for (final host in PlaybackProxy.publicCatalogHosts) {
      expect(PlaybackProxy.resolve(Uri.https(host)), 'PROXY 127.0.0.1:7890');
      expect(
        const PlaybackProxySettings(
          PlaybackProxyMode.bangumiOnly,
        ).requiresDirectConnection(Uri.https(host)),
        isFalse,
      );
    }
  });
}
