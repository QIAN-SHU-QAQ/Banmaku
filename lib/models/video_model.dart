class VideoModel {
  final String id;
  final String title;
  final String? cover;
  final String? description;
  final double? rating;
  final String? year;
  final DateTime? airDate;
  final int? collectionCount;
  final int? ratingCount;
  final String? region;
  final String? genre;
  final String? source;
  final String? sourceUrl;
  final String? sourceConfigId;
  final List<EpisodeModel>? episodes;
  final DateTime? updatedAt;

  VideoModel({
    required this.id,
    required this.title,
    this.cover,
    this.description,
    this.rating,
    this.year,
    this.airDate,
    this.collectionCount,
    this.ratingCount,
    this.region,
    this.genre,
    this.source,
    this.sourceUrl,
    this.sourceConfigId,
    this.episodes,
    this.updatedAt,
  });

  factory VideoModel.fromJson(Map<String, dynamic> json) {
    return VideoModel(
      id: json['id'] as String,
      title: json['title'] as String,
      cover: json['cover'] as String?,
      description: json['description'] as String?,
      rating: (json['rating'] as num?)?.toDouble(),
      year: json['year'] as String?,
      airDate: parseAirDate(json['airDate']),
      collectionCount: (json['collectionCount'] as num?)?.toInt(),
      ratingCount: (json['ratingCount'] as num?)?.toInt(),
      region: json['region'] as String?,
      genre: json['genre'] as String?,
      source: json['source'] as String?,
      sourceUrl: json['sourceUrl'] as String?,
      sourceConfigId: json['sourceConfigId'] as String?,
      episodes:
          (json['episodes'] as List?)
              ?.map((e) => EpisodeModel.fromJson(e as Map<String, dynamic>))
              .toList(),
      updatedAt:
          json['updatedAt'] != null
              ? DateTime.parse(json['updatedAt'] as String)
              : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'cover': cover,
      'description': description,
      'rating': rating,
      'year': year,
      if (airDate != null)
        'airDate': airDate!.toIso8601String().substring(0, 10),
      if (collectionCount != null) 'collectionCount': collectionCount,
      if (ratingCount != null) 'ratingCount': ratingCount,
      if (region != null) 'region': region,
      'genre': genre,
      'source': source,
      'sourceUrl': sourceUrl,
      if (sourceConfigId != null) 'sourceConfigId': sourceConfigId,
      'episodes': episodes?.map((e) => e.toJson()).toList(),
      'updatedAt': updatedAt?.toIso8601String(),
    };
  }

  VideoModel copyWith({
    String? id,
    String? title,
    String? cover,
    String? description,
    double? rating,
    String? year,
    DateTime? airDate,
    int? collectionCount,
    int? ratingCount,
    String? region,
    String? genre,
    String? source,
    String? sourceUrl,
    String? sourceConfigId,
    List<EpisodeModel>? episodes,
    DateTime? updatedAt,
  }) {
    return VideoModel(
      id: id ?? this.id,
      title: title ?? this.title,
      cover: cover ?? this.cover,
      description: description ?? this.description,
      rating: rating ?? this.rating,
      year: year ?? this.year,
      airDate: airDate ?? this.airDate,
      collectionCount: collectionCount ?? this.collectionCount,
      ratingCount: ratingCount ?? this.ratingCount,
      region: region ?? this.region,
      genre: genre ?? this.genre,
      source: source ?? this.source,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      sourceConfigId: sourceConfigId ?? this.sourceConfigId,
      episodes: episodes ?? this.episodes,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Partial and impossible dates remain unknown instead of rolling into a season.
DateTime? parseAirDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return null;
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
    return null;
  }
  return DateTime(parsed.year, parsed.month, parsed.day);
}

class EpisodeModel {
  final String id;
  final String title;
  final String url;
  final int? index;
  final String? playUrl;

  /// [url] 是否为可直接播放的媒体地址（m3u8/mp4 等，可能带签名且会轮换）。
  ///
  /// 由数据源显式声明：LziApiScraper 的 vod_play_url 是媒体地址；页面型
  /// 数据源的 url 是详情页地址。续播/弹幕关联用该标记区分“页面身份”与
  /// “易失媒体地址”，不能靠扩展名黑名单猜测。
  final bool urlIsMediaPlayback;

  EpisodeModel({
    required this.id,
    required this.title,
    required this.url,
    this.index,
    this.playUrl,
    this.urlIsMediaPlayback = false,
  });

  factory EpisodeModel.fromJson(Map<String, dynamic> json) {
    return EpisodeModel(
      id: json['id'] as String,
      title: json['title'] as String,
      url: json['url'] as String,
      index: json['index'] as int?,
      playUrl: json['playUrl'] as String?,
      urlIsMediaPlayback: json['urlIsMediaPlayback'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'url': url,
      'index': index,
      'playUrl': playUrl,
      'urlIsMediaPlayback': urlIsMediaPlayback,
    };
  }
}
