import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/bangumi_info.dart';
import '../models/video_model.dart';
import '../models/discovery_query.dart';
import 'catalog_transport.dart';

/// Bangumi 搜索候选（R7：不再直接取搜索首项）。
class BangumiSubjectCandidate {
  const BangumiSubjectCandidate({
    required this.subjectId,
    required this.name,
    this.nameCn,
    this.date,
    this.score = 0,
  });

  final int subjectId;
  final String name;
  final String? nameCn;
  final String? date;
  final double score;

  String get displayTitle =>
      (nameCn?.trim().isNotEmpty ?? false) ? nameCn!.trim() : name.trim();
}

/// Bangumi (api.bgm.tv) 公开接口封装：标题搜索 → 评分/制作人员/角色。
///
/// bgm.tv 要求非默认 UA；网络/解析失败一律返回 null（静默降级）。
///
/// R7 改进：
/// - 搜索结果按标题（含中文名）相似度排序，选择最匹配项而不是首项；
/// - 相似度低于阈值时返回 null，避免错误关联；
/// - 角色接口失败时仍返回评分/制作人员（部分降级）；
/// - 支持调用方传入已确认的 subjectId（手动纠正/缓存复用）。
/// Bangumi 查询结果状态：区分「成功」「无可靠匹配」和「服务不可用」，
/// 详情页据此分别展示资料、手选入口或可重试的降级提示。
enum BangumiLookupStatus { success, noMatch, unavailable }

class BangumiLookupResult {
  const BangumiLookupResult._(this.status, {this.info, this.partial = false});

  const BangumiLookupResult.success(BangumiInfo info, {bool partial = false})
    : this._(BangumiLookupStatus.success, info: info, partial: partial);

  const BangumiLookupResult.noMatch() : this._(BangumiLookupStatus.noMatch);

  const BangumiLookupResult.unavailable()
    : this._(BangumiLookupStatus.unavailable);

  final BangumiLookupStatus status;
  final BangumiInfo? info;

  /// 评分/制作人员可用，但角色接口失败时为 true。
  final bool partial;
}

class BangumiApi {
  BangumiApi({Dio? dio, Dio? mirrorDio, CatalogTransport? transport})
    : _transport =
          transport ??
          CatalogTransport(
            origin: dio,
            mirror: mirrorDio,
            mirrorFirst: dio == null,
            includeMirror: dio == null || mirrorDio != null,
            persistHealth: dio == null,
          );

  final CatalogTransport _transport;

  /// Scopes cancellation/manual retry without changing overridable query methods.
  Future<T> withRequestOptions<T>(
    Future<T> Function() action, {
    CancelToken? cancelToken,
    bool retryUnhealthy = false,
  }) => _transport.operation(
    action,
    cancelToken: cancelToken,
    retryUnhealthy: retryUnhealthy,
  );

  Future<T> _request<T>(
    Future<T> Function(Dio client, CancelToken token) send, {
    CancelToken? cancelToken,
    bool retryUnhealthy = false,
  }) => _transport.request(
    send,
    cancelToken: cancelToken,
    retryUnhealthy: retryUnhealthy,
  );

  /// 候选低于该相似度时视为不匹配。
  static const double minMatchScore = 0.5;

  /// 参与制作人员卡的 infobox 键白名单（其余是发售日期等元数据，不入卡）
  static const _staffKeys = {
    '原作',
    '导演',
    '系列构成',
    '脚本',
    '人物原案',
    '人物设定',
    '音乐',
    '音响监督',
    '美术监督',
    '色彩设计',
    '摄影监督',
    '动画制作',
    '制作公司',
    '出品',
  };

  static const browseTags = {'国产动漫': '国产', '日本动漫': '日本'};
  // The public search API caps limit at 20. Keep offsets in the same units.
  static const _catalogPageSize = 20;

  Future<List<dynamic>> _searchRows(
    String keyword, {
    int? catalogPage,
    int pageSize = _catalogPageSize,
    String? browseTag,
  }) => _request((client, token) async {
    final search = await client.post(
      '/v0/search/subjects',
      cancelToken: token,
      queryParameters:
          catalogPage == null
              ? null
              : {'limit': pageSize, 'offset': (catalogPage - 1) * pageSize},
      data: {
        'keyword': keyword,
        if (catalogPage != null) 'sort': browseTag == null ? 'match' : 'heat',
        'filter': {
          'type': [2],
          if (catalogPage != null) 'nsfw': false,
          if (browseTag != null) 'tag': [browseTag],
        },
      },
    );
    final data = search.data;
    final rows = data is Map ? data['data'] : null;
    if (rows is! List) throw const FormatException('作品库响应缺少条目列表');
    return rows;
  });

  /// Search the animation catalog in Bangumi's relevance order.
  Future<List<VideoModel>> searchCatalog(String title, {int page = 1}) async {
    final keyword = title.trim();
    if (keyword.isEmpty) return [];
    return _catalogWorks(await _searchRows(keyword, catalogPage: page));
  }

  /// Browse each regional tag by popularity. The combined feed takes a page
  /// from both regions, alternating entries so each region appears up front.
  Future<List<VideoModel>> browseCatalog(
    String category, {
    int page = 1,
  }) async {
    final query = DiscoveryQuery.tryParse(category);
    if (query != null) return browseDiscovery(query, page: page);
    final tag = browseTags[category];
    if (tag != null) {
      return _catalogWorks(await _browseRows(tag, page, _catalogPageSize));
    }
    if (category != '全部') throw ArgumentError.value(category, 'category');
    const regionalPageSize = _catalogPageSize ~/ 2;
    final pages = await Future.wait([
      for (final tag in browseTags.values)
        _browseRows(tag, page, regionalPageSize),
    ]);
    return _catalogWorks([
      for (var i = 0; i < regionalPageSize; i++)
        for (final rows in pages)
          if (i < rows.length) rows[i],
    ]);
  }

  Future<List<dynamic>> _browseRows(String tag, int page, int limit) {
    return _searchRows('', catalogPage: page, pageSize: limit, browseTag: tag);
  }

  Future<List<VideoModel>> browseDiscovery(
    DiscoveryQuery query, {
    int page = 1,
  }) async {
    final rows = await _request((client, token) async {
      final response = await client.post(
        '/v0/search/subjects',
        cancelToken: token,
        queryParameters: {
          'limit': _catalogPageSize,
          'offset': (page - 1) * _catalogPageSize,
        },
        data: {
          'keyword': '',
          'sort': query.sort,
          'filter': {
            'type': [2],
            'nsfw': false,
            'air_date': query.airDateFilter,
            if (query.region.tag != null) 'tag': [query.region.tag],
          },
        },
      );
      final data = response.data;
      if (data is! Map || data['data'] is! List) {
        throw const FormatException('作品库响应缺少条目列表');
      }
      return data['data'] as List;
    });
    final works = _catalogWorks(rows);
    return query.select(
      query.region == DiscoveryRegion.all
          ? works
          : works.map((work) => work.copyWith(region: query.region.label)),
    );
  }

  List<VideoModel> _catalogWorks(List<dynamic> rows) {
    final works = <String, VideoModel>{};
    for (final row in rows.whereType<Map>()) {
      final id = row['id'];
      if (id is! int || id <= 0 || row['type'] != 2 || row['nsfw'] == true) {
        continue;
      }
      final title = _catalogText(row['name_cn']) ?? _catalogText(row['name']);
      if (title == null) continue;
      final images = row['images'];
      final cover =
          images is Map
              ? _catalogText(images['common']) ??
                  _catalogText(images['large']) ??
                  _catalogText(images['medium'])
              : null;
      final date = parseAirDate(_catalogText(row['date']));
      final rating = row['rating'];
      final score = rating is Map ? rating['score'] : null;
      final collections = row['collection'];
      final tags = row['meta_tags'];
      final genres =
          tags is List
              ? tags
                  .whereType<String>()
                  .map((tag) => tag.trim())
                  .where((tag) => tag.isNotEmpty)
                  .take(4)
                  .join('、')
              : null;
      final key = 'bangumi:$id';
      works.putIfAbsent(
        key,
        () => VideoModel(
          id: key,
          title: title,
          cover: cover,
          description: _catalogText(row['summary']),
          year: date?.year.toString(),
          airDate: date,
          collectionCount:
              collections is Map
                  ? collections.values.whereType<num>().fold<int>(
                    0,
                    (sum, n) => sum + n.toInt(),
                  )
                  : null,
          ratingCount:
              rating is Map && rating['total'] is num
                  ? (rating['total'] as num).toInt()
                  : null,
          region:
              tags is List && (tags.contains('国产') || tags.contains('中国'))
                  ? '国产动漫'
                  : tags is List && tags.contains('日本')
                  ? '日本动漫'
                  : null,
          genre: genres,
          rating: score is num && score > 0 ? score.toDouble() : null,
        ),
      );
    }
    return works.values.toList();
  }

  static String? _catalogText(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }

  /// 搜索动画候选并按匹配度排序。
  Future<List<BangumiSubjectCandidate>> searchSubjects(String title) async {
    final keyword = title.trim();
    if (keyword.isEmpty) return const [];
    final list = await _searchRows(keyword);
    if (list.isEmpty) return const [];

    final candidates = <BangumiSubjectCandidate>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = raw['id'];
      if (id is! num) continue;
      final name = (raw['name'] as String?)?.trim() ?? '';
      final nameCn = (raw['name_cn'] as String?)?.trim();
      final date = (raw['date'] as String?)?.trim();
      candidates.add(
        BangumiSubjectCandidate(
          subjectId: id.toInt(),
          name: name,
          nameCn: nameCn,
          date: date,
        ),
      );
    }

    final queryYear = _extractYear(title);
    final querySeason = _extractSeason(title);
    final scored =
        candidates
            .map((candidate) {
              // 明确季号冲突的候选直接排除（第二季不能匹配第一季）。
              final candidateSeason = _extractSeason(
                '${candidate.nameCn ?? ''} ${candidate.name}',
              );
              if (querySeason != null &&
                  candidateSeason != null &&
                  querySeason != candidateSeason) {
                return null;
              }
              var score = _matchScore(title, candidate);
              // 季号明确匹配时提升优先级，避免被同名无季号条目以微弱优势
              // 拖入“无法唯一确定”的并列。
              if (querySeason != null &&
                  candidateSeason != null &&
                  querySeason == candidateSeason) {
                score += 0.1;
              }
              final candidateYear = _extractYear(candidate.date ?? '');
              // 作品名里带年份时，年份不同的候选明显降权。
              if (queryYear != null &&
                  candidateYear != null &&
                  queryYear != candidateYear) {
                score -= 0.3;
              }
              return BangumiSubjectCandidate(
                subjectId: candidate.subjectId,
                name: candidate.name,
                nameCn: candidate.nameCn,
                date: candidate.date,
                score: score,
              );
            })
            .whereType<BangumiSubjectCandidate>()
            .toList()
          ..sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }

  /// 拉取 Bangumi 资料；[subjectId] 非空时直接使用该条目（手动纠正/缓存）。
  /// 查询 Bangumi 资料并区分失败原因。
  ///
  /// - 搜索/主体接口网络失败 → [BangumiLookupStatus.unavailable]（详情页可重试）；
  /// - 无候选、相似度不足、季号冲突或无法唯一确定 → [BangumiLookupStatus.noMatch]（详情页可手选）；
  /// - 主体成功但角色接口失败 → success + partial=true（保留评分/制作人员）。
  Future<BangumiLookupResult> lookup(String title, {int? subjectId}) =>
      withRequestOptions(() => _lookup(title, subjectId: subjectId));

  Future<BangumiLookupResult> _lookup(String title, {int? subjectId}) async {
    var resolvedId = subjectId;
    String? matchedTitle;
    if (resolvedId == null) {
      final List<BangumiSubjectCandidate> candidates;
      try {
        candidates = await searchSubjects(title);
      } catch (e) {
        debugPrint('BangumiApi 搜索失败，资料不可用: $e');
        return const BangumiLookupResult.unavailable();
      }
      if (candidates.isEmpty) {
        return const BangumiLookupResult.noMatch();
      }
      final best = candidates.first;
      if (best.score < minMatchScore) {
        debugPrint(
          'BangumiApi: 标题相似度不足（${best.score.toStringAsFixed(2)}），'
          '跳过自动匹配：$title',
        );
        return const BangumiLookupResult.noMatch();
      }
      // 无法唯一确认时（并列候选、同名不同年份等）不自动选首项，
      // 交给详情页手动匹配，避免把另一部作品的资料关联过来。
      if (candidates.length > 1 &&
          (best.score - candidates[1].score).abs() < 0.05) {
        debugPrint(
          'BangumiApi: 候选无法唯一确定（${best.displayTitle} / '
          '${candidates[1].displayTitle}），跳过自动匹配：$title',
        );
        return const BangumiLookupResult.noMatch();
      }
      resolvedId = best.subjectId;
      matchedTitle = best.displayTitle;
    }

    final fetched = await _fetchSubjectInfo(
      resolvedId,
      matchedTitle: matchedTitle,
    );
    final info = fetched.info;
    if (info == null) return const BangumiLookupResult.unavailable();
    return BangumiLookupResult.success(info, partial: fetched.charactersFailed);
  }

  /// 兼容旧调用：成功返回资料，无匹配/不可用返回 null。
  Future<BangumiInfo?> fetchInfo(String title, {int? subjectId}) async {
    final result = await lookup(title, subjectId: subjectId);
    return result.info;
  }

  /// 提取季号（第N季 / Season N / Nth Season），无法确定返回 null。
  static int? _extractSeason(String input) {
    final normalized = input.replaceAllMapped(
      RegExp(r'[\uFF10-\uFF19]'),
      (match) => String.fromCharCode(match.group(0)!.codeUnitAt(0) - 0xFEE0),
    );
    final patterns = <RegExp>[
      RegExp(r'第\s*([0-9一二三四五六七八九十]+)\s*[季期部]'),
      RegExp(r'season\s*([0-9]{1,2})', caseSensitive: false),
      RegExp(r'([0-9]{1,2})(?:st|nd|rd|th)\s*season', caseSensitive: false),
      RegExp(r'[Ss]([0-9]{1,2})(?![0-9])'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(normalized);
      if (match == null) continue;
      final raw = match.group(1)!;
      final value = int.tryParse(raw) ?? _parseChineseNumber(raw);
      if (value != null && value > 0) return value;
    }
    return null;
  }

  static int? _parseChineseNumber(String text) {
    const digits = {
      '一': 1,
      '二': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    if (text.isEmpty) return null;
    final tenIndex = text.indexOf('十');
    if (tenIndex < 0) return digits[text];
    final tensText = text.substring(0, tenIndex);
    final onesText = text.substring(tenIndex + 1);
    final tens = tensText.isEmpty ? 1 : (digits[tensText] ?? 0);
    final ones = onesText.isEmpty ? 0 : (digits[onesText] ?? 0);
    return tens * 10 + ones;
  }

  Future<({BangumiInfo? info, bool charactersFailed})> _fetchSubjectInfo(
    int subjectId, {
    String? matchedTitle,
  }) async {
    try {
      final subject = await _request((client, token) async {
        final response = await client.get(
          '/v0/subjects/$subjectId',
          cancelToken: token,
        );
        final data = response.data;
        if (data is! Map<String, dynamic>) {
          throw const FormatException('Bangumi 条目响应格式异常');
        }
        return data;
      });

      // 角色接口独立降级：失败时只保留评分/制作人员。
      var charactersRaw = const <dynamic>[];
      var charactersFailed = false;
      try {
        charactersRaw = await _request((client, token) async {
          final response = await client.get(
            '/v0/subjects/$subjectId/characters',
            cancelToken: token,
          );
          final data = response.data;
          if (data is! List) throw const FormatException('Bangumi 角色响应格式异常');
          return data;
        });
      } catch (e) {
        charactersFailed = true;
        debugPrint('BangumiApi: 获取角色失败，降级为部分资料: $e');
      }

      // 评分
      double? score;
      int? scoreCount;
      final rating = subject['rating'];
      if (rating is Map) {
        final rawScore = rating['score'];
        if (rawScore is num) score = rawScore.toDouble();
        final rawCount = rating['total'];
        if (rawCount is int) scoreCount = rawCount;
      }

      // 制作人员（infobox）
      final staff = <BangumiStaffEntry>[];
      final infobox = (subject['infobox'] as List?) ?? const [];
      for (final entry in infobox) {
        if (entry is! Map) continue;
        final key = entry['key']?.toString() ?? '';
        if (!_staffKeys.contains(key)) continue;
        final value = _flattenInfoboxValue(entry['value']);
        if (value != null && value.isNotEmpty) {
          staff.add(BangumiStaffEntry(role: key, name: value));
        }
        if (staff.length >= 8) break;
      }

      // 角色 + 声优
      // 解析校验也属于降级边界：actors 等字段格式异常时只丢弃角色资料，
      // 已取得的评分/制作人员必须保留，不能让整个 lookup 变成不可用。
      final characters = <BangumiCharacter>[];
      try {
        for (final raw in charactersRaw.take(12)) {
          if (raw is! Map) continue;
          final name = raw['name']?.toString();
          if (name == null || name.isEmpty) continue;
          final images = raw['images'];
          final actors = (raw['actors'] as List?) ?? const [];
          String? cv;
          for (final actor in actors) {
            if (actor is Map &&
                actor['name'] != null &&
                actor['name'].toString().isNotEmpty) {
              // 优先中文配音名
              if (actor['lang'] == 'cn') {
                cv = actor['name'].toString();
                break;
              }
              cv ??= actor['name'].toString();
            }
          }
          characters.add(
            BangumiCharacter(
              name: name,
              imageUrl:
                  images is Map
                      ? (images['medium']?.toString() ??
                          images['large']?.toString())
                      : null,
              cv: cv,
            ),
          );
        }
      } catch (e) {
        charactersFailed = true;
        characters.clear();
        debugPrint('BangumiApi: 解析角色失败，降级为部分资料: $e');
      }

      return (
        info: BangumiInfo(
          subjectId: subjectId,
          matchedTitle: matchedTitle,
          score: score,
          scoreCount: scoreCount,
          staff: staff,
          characters: characters,
        ),
        charactersFailed: charactersFailed,
      );
    } catch (e) {
      debugPrint('BangumiApi subject detail failed: $e');
      return (info: null, charactersFailed: false);
    }
  }

  double _matchScore(String query, BangumiSubjectCandidate candidate) {
    var best = 0.0;
    for (final name in [candidate.name, candidate.nameCn]) {
      if (name == null || name.trim().isEmpty) continue;
      // 基础相似度忽略季数标记，再用保留季数的相似度做区分：
      // 「QA 样本 第二季」应优先匹配带「第二季」的条目，而不是同名第一季。
      final base = _titleSimilarity(query, name);
      final withSeason = _titleSimilarityKeepSeason(query, name);
      final combined = base * 0.75 + withSeason * 0.25;
      if (combined > best) best = combined;
    }
    return best;
  }

  static String _normalizeTitle(String input) {
    var text = input.toLowerCase();
    text = text.replaceAllMapped(
      RegExp(r'[\uFF10-\uFF19\uFF21-\uFF3A\uFF41-\uFF5A]'),
      (match) => String.fromCharCode(match.group(0)!.codeUnitAt(0) - 0xFEE0),
    );
    text = text.replaceAll(
      RegExp(r'[\s\[\]\(\)（）【】「」『』《》〈〉,，.。!！?？:：;；~～\-—_/\\|·・×]'),
      '',
    );
    text = text.replaceAll(RegExp(r'第[0-9一二三四五六七八九十]+[季期部]'), '');
    text = text.replaceAll(RegExp(r'season[0-9]+'), '');
    return text;
  }

  static String _normalizeTitleKeepSeason(String input) {
    var text = input.toLowerCase();
    text = text.replaceAllMapped(
      RegExp(r'[\uFF10-\uFF19\uFF21-\uFF3A\uFF41-\uFF5A]'),
      (match) => String.fromCharCode(match.group(0)!.codeUnitAt(0) - 0xFEE0),
    );
    text = text.replaceAll(
      RegExp(r'[\s\[\]\(\)（）【】「」『』《》〈〉,，.。!！?？:：;；~～\-—_/\\|·・×]'),
      '',
    );
    return text;
  }

  static double _titleSimilarityKeepSeason(String a, String b) {
    final left = _normalizeTitleKeepSeason(a);
    final right = _normalizeTitleKeepSeason(b);
    if (left.isEmpty || right.isEmpty) return 0;
    if (left == right) return 1;
    if (left.contains(right) || right.contains(left)) return 0.85;
    final leftGrams = _bigrams(left);
    final rightGrams = _bigrams(right);
    if (leftGrams.isEmpty || rightGrams.isEmpty) return 0;
    final intersection = leftGrams.intersection(rightGrams).length;
    final union = leftGrams.length + rightGrams.length - intersection;
    return union == 0 ? 0 : intersection / union;
  }

  static double _titleSimilarity(String a, String b) {
    final left = _normalizeTitle(a);
    final right = _normalizeTitle(b);
    if (left.isEmpty || right.isEmpty) return 0;
    if (left == right) return 1;
    if (left.contains(right) || right.contains(left)) return 0.85;
    final leftGrams = _bigrams(left);
    final rightGrams = _bigrams(right);
    if (leftGrams.isEmpty || rightGrams.isEmpty) return 0;
    final intersection = leftGrams.intersection(rightGrams).length;
    final union = leftGrams.length + rightGrams.length - intersection;
    return union == 0 ? 0 : intersection / union;
  }

  static Set<String> _bigrams(String value) {
    if (value.length < 2) return {value};
    return {
      for (var i = 0; i < value.length - 1; i++) value.substring(i, i + 2),
    };
  }

  static int? _extractYear(String text) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(text);
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  /// infobox 的 value 可能是字符串、字符串数组或 [{v: '...'}] 数组
  String? _flattenInfoboxValue(dynamic value) {
    if (value is String) return value;
    if (value is List) {
      final parts = <String>[];
      for (final item in value) {
        if (item is String) {
          parts.add(item);
        } else if (item is Map && item['v'] != null) {
          parts.add(item['v'].toString());
        }
      }
      return parts.join('、');
    }
    return null;
  }
}
