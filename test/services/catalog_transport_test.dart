import 'dart:async';

import 'package:banmaku/services/catalog_transport.dart';
import 'package:banmaku/services/catalog_service_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('first call tries mirror; persisted success survives restart', () async {
    final calls = <String>[];
    Future<String> send(Dio client, CancelToken token) async {
      calls.add(client.options.baseUrl);
      if (calls.length == 1) throw const FormatException('broken');
      return 'ok';
    }

    final transport = CatalogTransport();
    expect(await transport.request(send), 'ok');
    expect(calls, [CatalogTransport.mirrorUrl, CatalogTransport.originUrl]);
    await transport.flushHealth();
    calls.clear();
    await CatalogTransport().request((client, token) async {
      calls.add(client.options.baseUrl);
      return 'ok';
    });
    expect(calls, [CatalogTransport.originUrl]);
  });

  test('empty response succeeds and 404 does not retry', () async {
    final transport = CatalogTransport(persistHealth: false);
    var calls = 0;
    expect(
      await transport.request((client, token) async {
        calls++;
        return <Object>[];
      }),
      isEmpty,
    );
    expect(calls, 1);
    await expectLater(
      transport.request((client, token) async {
        calls++;
        throw DioException.badResponse(
          statusCode: 404,
          requestOptions: RequestOptions(),
          response: Response(requestOptions: RequestOptions(), statusCode: 404),
        );
      }),
      throwsA(isA<DioException>()),
    );
    expect(calls, 2);
  });

  test(
    'node timeout cancels late work, falls back and ignores late error',
    () async {
      final transport = CatalogTransport(
        persistHealth: false,
        nodeBudget: const Duration(milliseconds: 20),
        operationBudget: const Duration(milliseconds: 100),
      );
      final late = Completer<String>();
      CancelToken? first;
      var calls = 0;
      expect(
        await transport.request((client, token) {
          calls++;
          if (calls == 1) {
            first = token;
            return late.future;
          }
          return Future.value('fallback');
        }),
        'fallback',
      );
      expect(first!.isCancelled, isTrue);
      late.completeError(StateError('late failure'));
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
    },
  );

  test('caller cancellation stops fallback immediately', () async {
    final transport = CatalogTransport(persistHealth: false);
    final cancel = CancelToken();
    var calls = 0;
    final future = transport.request((client, token) {
      calls++;
      return Completer<String>().future;
    }, cancelToken: cancel);
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    await expectLater(future, throwsA(isA<DioException>()));
    expect(calls, 1);
  });

  test('operation budget bounds both attempts including parsing', () async {
    final transport = CatalogTransport(
      persistHealth: false,
      nodeBudget: const Duration(milliseconds: 60),
      operationBudget: const Duration(milliseconds: 80),
    );
    final watch = Stopwatch()..start();
    await expectLater(
      transport.request((client, token) => Completer<String>().future),
      throwsA(isA<DioException>()),
    );
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });

  test('Retry-After suppresses failing node until manual probe', () async {
    var now = DateTime(2026, 12, 2);
    final transport = CatalogTransport(persistHealth: false, now: () => now);
    var mirrorCalls = 0;
    Future<String> send(Dio client, CancelToken token) async {
      if (client.options.baseUrl == CatalogTransport.mirrorUrl) {
        mirrorCalls++;
        final options = RequestOptions();
        throw DioException.badResponse(
          statusCode: 429,
          requestOptions: options,
          response: Response(
            requestOptions: options,
            statusCode: 429,
            headers: Headers.fromMap({
              'retry-after': ['120'],
            }),
          ),
        );
      }
      throw const FormatException('origin down');
    }

    await expectLater(transport.request(send), throwsA(anything));
    now = now.add(const Duration(seconds: 31));
    await expectLater(transport.request(send), throwsA(anything));
    expect(mirrorCalls, 1);
    await expectLater(
      transport.request(send, retryUnhealthy: true),
      throwsA(anything),
    );
    expect(mirrorCalls, 2);
  });
  test('retryable status matrix preserves client errors', () async {
    for (final status in [400, 401, 403, 404, 408, 429, 500, 503]) {
      final transport = CatalogTransport(persistHealth: false);
      var calls = 0;
      final future = transport.request((client, token) async {
        calls++;
        if (calls > 1) return 'ok';
        final options = RequestOptions();
        throw DioException.badResponse(
          statusCode: status,
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: status),
        );
      });
      if ([400, 401, 404].contains(status)) {
        await expectLater(future, throwsA(isA<DioException>()));
        expect(calls, 1, reason: '$status');
      } else {
        expect(await future, 'ok', reason: '$status');
        expect(calls, 2);
      }
    }
  });

  test('backoff escalates and a backward clock jump resets it', () async {
    var now = DateTime(2026, 12, 2);
    final transport = CatalogTransport(persistHealth: false, now: () => now);
    var calls = 0;
    Future<String> send(Dio client, CancelToken token) async {
      calls++;
      throw const FormatException('offline');
    }

    Future<void> fail() =>
        expectLater(transport.request(send), throwsA(anything));
    await fail();
    expect(calls, 2);
    now = now.add(const Duration(seconds: 29));
    await fail();
    expect(calls, 2);
    now = now.add(const Duration(seconds: 2));
    await fail();
    expect(calls, 4);
    now = now.add(const Duration(seconds: 119));
    await fail();
    expect(calls, 4);
    now = now.add(const Duration(seconds: 2));
    await fail();
    expect(calls, 6);
    now = now.subtract(const Duration(days: 1));
    await fail();
    expect(calls, 8);
  });

  test('synchronous parsing over node budget must fall back', () async {
    final transport = CatalogTransport(
      persistHealth: false,
      nodeBudget: const Duration(milliseconds: 5),
    );
    var calls = 0;
    expect(
      await transport.request((client, token) async {
        calls++;
        if (calls == 1) {
          final watch = Stopwatch()..start();
          while (watch.elapsedMilliseconds < 12) {
            /* synchronous decoder */
          }
        }
        return calls;
      }),
      2,
    );
  });
  test('multiple requests share one operation deadline', () async {
    final transport = CatalogTransport(
      persistHealth: false,
      nodeBudget: const Duration(seconds: 1),
      operationBudget: const Duration(milliseconds: 300),
    );
    var calls = 0;
    await expectLater(
      transport.operation(() async {
        await transport.request((client, token) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return 'ok';
        });
        await transport.request((client, token) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return 'too late';
        });
      }),
      throwsA(isA<DioException>()),
    );
    expect(calls, 2);
  });
  test('configured public endpoint is tried before default services', () async {
    final transport = CatalogTransport(
      persistHealth: false,
      services: const CatalogServiceSettings(
        customApiOrigin: 'https://custom.test',
      ),
    );
    final calls = <String>[];
    expect(
      await transport.request((client, token) async {
        calls.add(client.options.baseUrl);
        if (calls.length == 1) {
          throw const FormatException('custom unavailable');
        }
        return 'fallback';
      }),
      'fallback',
    );
    expect(calls, ['https://custom.test', CatalogTransport.mirrorUrl]);
  });

  test(
    'endpoint changes do not inherit another endpoint health preference',
    () async {
      final first = CatalogTransport(
        services: const CatalogServiceSettings(
          customApiOrigin: 'https://old.test',
        ),
      );
      await first.request((client, token) async => 'ok');
      await first.flushHealth();
      final calls = <String>[];
      final second = CatalogTransport(
        services: const CatalogServiceSettings(
          customApiOrigin: 'https://new.test',
        ),
      );
      await second.request((client, token) async {
        calls.add(client.options.baseUrl);
        return 'ok';
      });
      expect(calls, ['https://new.test']);
    },
  );
}
