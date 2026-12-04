import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AiringEpisode {
  const AiringEpisode({
    required this.airingAt,
    required this.title,
    required this.episode,
    this.coverUrl,
    this.mediaId,
  });

  final DateTime airingAt;
  final String title;
  final int episode;
  final String? coverUrl;
  final int? mediaId;
}

typedef AiringScheduleLoader =
    Future<List<AiringEpisode>> Function(
      DateTime start,
      DateTime end, {
      CancelToken? cancelToken,
    });

class AiringScheduleRepository {
  AiringScheduleRepository({Dio? dio, bool? persistCache})
    : _persistCache = persistCache ?? dio == null,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 12),
            ),
          );

  static const _url = 'https://graphql.anilist.co';
  static const _query = r'''
    query AiringWeek($page: Int!, $after: Int!, $before: Int!) {
      Page(page: $page, perPage: 50) {
        pageInfo { hasNextPage }
        airingSchedules(airingAt_greater: $after, airingAt_lesser: $before, sort: [TIME]) {
          airingAt
          episode
          media {
            id
            isAdult
            title { native romaji english }
            coverImage { medium }
          }
        }
      }
    }
  ''';

  final Dio _dio;
  final bool _persistCache;
  static Future<void> _cacheWrites = Future.value();
  static const _cacheKey = 'airing_schedule_cache_v1';
  DateTime? cachedAt;

  /// Fetches [start, end), converting AniList Unix timestamps to local time.
  Future<List<AiringEpisode>> load(
    DateTime start,
    DateTime end, {
    CancelToken? cancelToken,
  }) async {
    cachedAt = null;
    try {
      final entries = await _fetch(start, end, cancelToken: cancelToken);
      if (_persistCache && cancelToken?.isCancelled != true) {
        unawaited(_save(start, end, entries).catchError((Object _) {}));
      }
      return entries;
    } catch (_) {
      if (!_persistCache || cancelToken?.isCancelled == true) rethrow;
      final cached = await _read(start, end);
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
      if (cached != null) return cached;
      rethrow;
    }
  }

  String _rangeKey(DateTime start, DateTime end) =>
      '${start.millisecondsSinceEpoch}:${end.millisecondsSinceEpoch}';

  Future<void> _save(
    DateTime start,
    DateTime end,
    List<AiringEpisode> entries,
  ) {
    final row = {
      'at': DateTime.now().toUtc().toIso8601String(),
      'entries': [
        for (final entry in entries)
          {
            'airingAt': entry.airingAt.millisecondsSinceEpoch ~/ 1000,
            'episode': entry.episode,
            'media': {
              'id': entry.mediaId,
              'isAdult': false,
              'title': {'native': entry.title},
              'coverImage': {'medium': entry.coverUrl},
            },
          },
      ],
    };
    final operation = _cacheWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      var ranges = <String, dynamic>{};
      try {
        ranges = Map<String, dynamic>.from(
          jsonDecode(prefs.getString(_cacheKey) ?? '{}') as Map,
        );
      } catch (_) {
        // A fresh request can replace a damaged public schedule cache.
      }
      final key = _rangeKey(start, end);
      ranges.remove(key);
      ranges[key] = row;
      while (ranges.length > 8) {
        ranges.remove(ranges.keys.first);
      }
      await prefs.setString(_cacheKey, jsonEncode(ranges));
    });
    _cacheWrites = operation.catchError((Object _) {});
    return operation;
  }

  Future<List<AiringEpisode>?> _read(DateTime start, DateTime end) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ranges = jsonDecode(prefs.getString(_cacheKey) ?? '{}') as Map;
      final row = ranges[_rangeKey(start, end)] as Map?;
      if (row == null) return null;
      final at = DateTime.tryParse(row['at'] as String? ?? '');
      if (at == null ||
          DateTime.now().difference(at).isNegative ||
          DateTime.now().difference(at) > const Duration(days: 7)) {
        return null;
      }
      final entries = [
        for (final entry in (row['entries'] as List).whereType<Map>())
          if (_parse(entry) case final parsed?)
            if (!parsed.airingAt.isBefore(start) &&
                parsed.airingAt.isBefore(end))
              parsed,
      ];
      cachedAt = at;
      return entries;
    } catch (_) {
      return null;
    }
  }

  Future<List<AiringEpisode>> _fetch(
    DateTime start,
    DateTime end, {
    CancelToken? cancelToken,
  }) async {
    final entries = <AiringEpisode>[];
    final after = start.millisecondsSinceEpoch ~/ 1000 - 1;
    final before = end.millisecondsSinceEpoch ~/ 1000;
    for (var page = 1; ; page++) {
      final response = await _dio.post<Map<String, dynamic>>(
        _url,
        data: {
          'query': _query,
          'variables': {'page': page, 'after': after, 'before': before},
        },
        options: Options(contentType: Headers.jsonContentType),
        cancelToken: cancelToken,
      );
      final data = response.data;
      final payload = data?['data'];
      final result = payload is Map ? payload['Page'] : null;
      final pageInfo = result is Map ? result['pageInfo'] : null;
      final rawEntries = result is Map ? result['airingSchedules'] : null;
      final hasNextPage = pageInfo is Map ? pageInfo['hasNextPage'] : null;
      if (data?['errors'] != null ||
          rawEntries is! List ||
          hasNextPage is! bool) {
        throw const FormatException('Invalid AniList airing schedule');
      }

      for (final raw in rawEntries.whereType<Map>()) {
        final entry = _parse(raw);
        if (entry != null &&
            !entry.airingAt.isBefore(start) &&
            entry.airingAt.isBefore(end)) {
          entries.add(entry);
        }
      }
      if (!hasNextPage) break;
    }
    entries.sort((a, b) => a.airingAt.compareTo(b.airingAt));
    return entries;
  }

  static AiringEpisode? _parse(Map raw) {
    final timestamp = raw['airingAt'];
    final episode = raw['episode'];
    final media = raw['media'];
    if (timestamp is! int ||
        episode is! int ||
        episode < 1 ||
        media is! Map ||
        media['isAdult'] != false) {
      return null;
    }
    final names = media['title'];
    if (names is! Map) return null;
    final titles = [names['native'], names['romaji'], names['english']]
        .whereType<String>()
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty);
    if (titles.isEmpty) return null;
    final cover = media['coverImage'];
    final coverUrl = cover is Map ? cover['medium'] : null;
    return AiringEpisode(
      airingAt: DateTime.fromMillisecondsSinceEpoch(timestamp * 1000),
      title: titles.first,
      episode: episode,
      coverUrl: coverUrl is String && coverUrl.isNotEmpty ? coverUrl : null,
      mediaId:
          media['id'] is int && media['id'] > 0 ? media['id'] as int : null,
    );
  }
}
