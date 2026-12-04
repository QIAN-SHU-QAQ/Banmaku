import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catalog_service_settings.dart';

/// Routing and health for anonymous public catalog requests only. Image health
/// is deliberately independent. Never reuse authenticated account clients here.
class CatalogTransport {
  CatalogTransport({
    Dio? origin,
    Dio? mirror,
    bool mirrorFirst = true,
    this.persistHealth = true,
    this.nodeBudget = const Duration(seconds: 5),
    this.operationBudget = const Duration(seconds: 10),
    DateTime Function()? now,
    bool includeMirror = true,
    CatalogServiceSettings? services,
  }) : _now = now ?? DateTime.now,
       _nodes = _buildNodes(
         origin,
         mirror,
         mirrorFirst,
         includeMirror,
         services ?? CatalogServiceSettings.current.value,
       );

  static List<_Node> _buildNodes(
    Dio? origin,
    Dio? mirror,
    bool mirrorFirst,
    bool includeMirror,
    CatalogServiceSettings services,
  ) {
    final custom = origin == null ? services.customApiOrigin : null;
    final nodes = <_Node>[
      if (custom != null) _Node('custom:$custom', _client(custom)),
      if (mirrorFirst && includeMirror && custom != mirrorUrl)
        _Node('mirror', mirror ?? _client(mirrorUrl)),
      if (custom != originUrl) _Node('origin', origin ?? _client(originUrl)),
      if (!mirrorFirst && includeMirror && custom != mirrorUrl)
        _Node('mirror', mirror ?? _client(mirrorUrl)),
    ];
    return nodes;
  }

  String get _configuration => _nodes.map((node) => node.id).join('|');

  /// Isolated anonymous client for diagnostics; redirects and ambient account
  /// headers are intentionally excluded.
  static Dio publicClient(String origin) {
    final parsed = CatalogServiceSettings.parseOrigin(origin);
    if (parsed == null) throw const FormatException('Invalid catalog origin');
    return _client(parsed);
  }

  static const originUrl = 'https://api.bgm.tv';
  static const mirrorUrl = 'https://bgmapi.anibt.net';
  static const _healthKey = 'catalog_api_health_v1';
  static final _operationKey = Object();
  final bool persistHealth;
  final Duration nodeBudget;
  final Duration operationBudget;
  final DateTime Function() _now;
  final List<_Node> _nodes;
  String? _lastSuccess;
  DateTime? _observedAt;
  Future<void>? _loading;
  Future<void> _writing = Future.value();
  SharedPreferences? _prefs;

  static Dio _client(String url) => Dio(
    BaseOptions(
      baseUrl: url,
      connectTimeout: const Duration(seconds: 5),
      sendTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
      headers: {
        'User-Agent': 'Banmaku/1.0 (https://github.com/QIAN-SHU-QAQ/Banmaku)',
        'Accept': 'application/json',
      },
    ),
  );

  /// Shares cancellation and one total deadline across multi-request operations.
  /// Zone scoping keeps concurrent callers independent and preserves API mocks.
  Future<T> operation<T>(
    Future<T> Function() action, {
    CancelToken? cancelToken,
    bool retryUnhealthy = false,
  }) {
    final parent = Zone.current[_operationKey] as _Operation?;
    if (parent != null && cancelToken == null && !retryUnhealthy) {
      return action();
    }
    final budget = parent == null ? operationBudget : parent.remaining;
    return runZoned(
      action,
      zoneValues: {
        _operationKey: _Operation(
          budget,
          cancelToken ?? parent?.token,
          retryUnhealthy || (parent?.retryUnhealthy ?? false),
        ),
      },
    );
  }

  Future<T> request<T>(
    Future<T> Function(Dio client, CancelToken token) send, {
    CancelToken? cancelToken,
    bool retryUnhealthy = false,
  }) async {
    final scope = Zone.current[_operationKey] as _Operation?;
    cancelToken ??= scope?.token;
    retryUnhealthy = retryUnhealthy || (scope?.retryUnhealthy ?? false);
    final available = scope?.remaining ?? operationBudget;
    final totalBudget =
        available < operationBudget ? available : operationBudget;
    final watch = Stopwatch()..start();
    _checkCancelled(cancelToken);
    if (totalBudget <= Duration.zero) throw _timeout();
    // Loading preferences also belongs to the operation budget.
    await _bounded(
      _loading ??= _load(),
      totalBudget,
      CancelToken(),
      cancelToken,
    );
    _checkCancelled(cancelToken);
    final now = _now();
    if (_observedAt != null &&
        now.isBefore(_observedAt!.subtract(const Duration(minutes: 5)))) {
      for (final node in _nodes) {
        node.failures = 0;
        node.retryAt = null;
      }
    }
    _observedAt = now;
    final ordered = [..._nodes];
    if (_lastSuccess != null) {
      ordered.sort(
        (a, b) =>
            a.id == _lastSuccess
                ? -1
                : b.id == _lastSuccess
                ? 1
                : 0,
      );
    }
    Object? lastError;
    StackTrace? lastStack;
    for (final node in ordered) {
      _checkCancelled(cancelToken);
      if (!retryUnhealthy &&
          node.retryAt != null &&
          now.isBefore(node.retryAt!)) {
        continue;
      }
      final remaining = totalBudget - watch.elapsed;
      if (remaining <= Duration.zero) throw _timeout();
      final budget = remaining < nodeBudget ? remaining : nodeBudget;
      final token = CancelToken();
      final nodeWatch = Stopwatch()..start();
      try {
        final result = await _bounded(
          Future.sync(() => send(node.client, token)),
          budget,
          token,
          cancelToken,
        );
        _checkCancelled(cancelToken);
        // Do not count a response that finished after the operation deadline.
        if (watch.elapsed >= totalBudget || nodeWatch.elapsed >= budget) {
          token.cancel("Catalog deadline exceeded");
          throw _timeout();
        }
        node.failures = 0;
        node.retryAt = null;
        _lastSuccess = node.id;
        _save();
        return result;
      } catch (error, stack) {
        _checkCancelled(cancelToken);
        if (!_retryable(error)) rethrow;
        lastError = error;
        lastStack = stack;
        node.failures++;
        final delays = [
          const Duration(seconds: 30),
          const Duration(minutes: 2),
          const Duration(minutes: 10),
        ];
        final delay =
            _retryAfter(error) ?? delays[(node.failures - 1).clamp(0, 2)];
        node.retryAt = _now().add(delay);
        _save();
      }
    }
    if (lastError != null) Error.throwWithStackTrace(lastError, lastStack!);
    throw DioException(
      requestOptions: RequestOptions(),
      type: DioExceptionType.connectionError,
      message: 'Public catalog nodes are temporarily unavailable',
    );
  }

  static void _checkCancelled(CancelToken? token) {
    if (token?.isCancelled ?? false) throw token!.cancelError!;
  }

  // Both late success and late failure remain observed by Future.any. Cancel
  // the actual HTTP request as well, so a timeout cannot leave sockets running.
  static Future<T> _bounded<T>(
    Future<T> work,
    Duration budget,
    CancelToken token,
    CancelToken? caller,
  ) async {
    Timer? timer;
    final timeout = Completer<T>();
    timer = Timer(budget, () {
      timeout.completeError(_timeout());
      token.cancel('Catalog deadline exceeded');
    });
    try {
      return await Future.any([
        work,
        timeout.future,
        if (caller != null)
          caller.whenCancel.then<T>((error) {
            token.cancel(error.message);
            throw error;
          }),
      ]);
    } finally {
      timer.cancel();
    }
  }

  static DioException _timeout() => DioException(
    requestOptions: RequestOptions(),
    type: DioExceptionType.receiveTimeout,
    message: 'Public catalog request budget exceeded',
  );

  static bool _retryable(Object error) {
    if (error is FormatException) return true;
    if (error is! DioException || error.type == DioExceptionType.cancel) {
      return false;
    }
    final status = error.response?.statusCode;
    return status == null ||
        status == 403 ||
        status == 408 ||
        status == 429 ||
        (status >= 500 && status < 600);
  }

  Duration? _retryAfter(Object error) {
    if (error is! DioException || error.response?.statusCode != 429) {
      return null;
    }
    final raw = error.response?.headers.value('retry-after');
    if (raw == null) return null;
    final seconds = int.tryParse(raw.trim());
    if (seconds != null && seconds >= 0) return Duration(seconds: seconds);
    try {
      final delay = HttpDate.parse(raw).difference(_now());
      return delay.isNegative ? Duration.zero : delay;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    if (!persistHealth) return;
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_healthKey);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['configuration'] != _configuration) return;
      _lastSuccess = data['lastSuccess'] as String?;
      _observedAt = DateTime.tryParse(data['observedAt'] as String? ?? '');
      for (final node in _nodes) {
        final saved = data[node.id];
        if (saved is! Map) continue;
        node.failures = (saved['failures'] as int? ?? 0).clamp(0, 3);
        node.retryAt = DateTime.tryParse(saved['retryAt'] as String? ?? '');
      }
    } catch (_) {
      /* Missing plugins or corrupt health must not prevent access. */
    }
  }

  void _save() {
    final prefs = _prefs;
    if (!persistHealth || prefs == null) return;
    final snapshot = jsonEncode({
      'configuration': _configuration,
      'lastSuccess': _lastSuccess,
      'observedAt': _now().toIso8601String(),
      for (final node in _nodes)
        node.id: {
          'failures': node.failures,
          'retryAt': node.retryAt?.toIso8601String(),
        },
    });
    _writing = _writing
        .then((_) async {
          await prefs.setString(_healthKey, snapshot);
        })
        .catchError((Object _) {});
  }

  /// Allows deterministic shutdown/tests without putting persistence on the HTTP deadline.
  Future<void> flushHealth() => _writing;
}

class _Node {
  _Node(this.id, this.client);
  final String id;
  final Dio client;
  int failures = 0;
  DateTime? retryAt;
}

class _Operation {
  _Operation(this.budget, this.token, this.retryUnhealthy);
  final Duration budget;
  final CancelToken? token;
  final bool retryUnhealthy;
  final Stopwatch watch = Stopwatch()..start();
  Duration get remaining => budget - watch.elapsed;
}
