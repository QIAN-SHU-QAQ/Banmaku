import 'dart:async';

import 'package:banmaku/shared/widgets/bangumi_image.dart';
import 'package:flutter/material.dart';

import '../../../models/video_model.dart';
import '../../../models/discovery_query.dart';
import '../cover_url.dart';

/// Scenic brand artwork is decorative; the foreground cover identifies the work.
class DiscoveryHero extends StatefulWidget {
  const DiscoveryHero({
    super.key,
    required this.videos,
    required this.padding,
    required this.onOpen,
    required this.viewportHeight,
    this.onFavorite,
    this.isFavorite,
    this.onPresented,
    this.onBatchChanged,
  });
  final List<VideoModel> videos;
  final EdgeInsets padding;
  final ValueChanged<VideoModel> onOpen;
  final ValueChanged<VideoModel>? onFavorite;
  final bool Function(VideoModel)? isFavorite;
  final double viewportHeight;
  final ValueChanged<VideoModel>? onPresented;
  final ValueChanged<Set<String>>? onBatchChanged;
  @override
  State<DiscoveryHero> createState() => _DiscoveryHeroState();
}

class _DiscoveryHeroState extends State<DiscoveryHero> {
  static const _batchSize = 4;
  final _failedCovers = <String>{};
  Timer? _rotation;
  final _seen = <String>{};
  List<String> _batch = [];
  int _selection = 0;
  bool _hovering = false;
  bool _focused = false;

  List<VideoModel> get _candidates {
    final ids = <String>{};
    return [
      for (final video in widget.videos)
        if (discoveryCoverUrl(video.cover) case final cover?)
          if (!_failedCovers.contains(cover) && ids.add(video.id)) video,
    ];
  }

  @override
  void initState() {
    super.initState();
    _startRotation();
  }

  void _startRotation() {
    _rotation?.cancel();
    _rotation = Timer.periodic(const Duration(seconds: 12), (_) {
      if (_hovering ||
          _focused ||
          MediaQuery.disableAnimationsOf(context) ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final count = _candidates.length.clamp(0, _batchSize);
      if (count > 1) setState(() => _selection = (_selection + 1) % count);
    });
  }

  void _select(int index) {
    setState(() => _selection = index);
    _startRotation();
  }

  void _markFailed(String cover) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _failedCovers.add(cover)) setState(() {});
    });
  }

  @override
  void dispose() {
    _rotation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final candidates = _candidates;
    if (candidates.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onBatchChanged?.call({});
      });
      return const SizedBox.shrink();
    }
    _batch =
        _batch.where((id) => candidates.any((work) => work.id == id)).toList();
    if (_batch.isEmpty) {
      _batch = candidates.take(_batchSize).map((work) => work.id).toList();
    }
    final batch =
        _batch
            .map((id) => candidates.firstWhere((work) => work.id == id))
            .toList();
    final count = batch.length;
    final selected = _selection % count;
    final video = batch[selected];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      widget.onBatchChanged?.call(batch.map((work) => work.id).toSet());
      final render = context.findRenderObject();
      if (render is! RenderBox || !render.hasSize) return;
      final rect = render.localToGlobal(Offset.zero) & render.size;
      if (rect.intersect(Offset.zero & MediaQuery.sizeOf(context)).isEmpty) {
        return;
      }
      _seen.add(video.id);
      widget.onPresented?.call(video);
    });
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return Padding(
      padding: widget.padding,
      child: MouseRegion(
        onEnter: (_) => _hovering = true,
        onExit: (_) => _hovering = false,
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (value) => _focused = value,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 680;
              final compact = widget.viewportHeight < 690;
              final extra = (MediaQuery.textScalerOf(context).scale(16) - 16)
                  .clamp(0.0, 40.0);
              final height =
                  (narrow
                      ? 340.0
                      : compact
                      ? 340.0
                      : 352.0) +
                  extra * 16;
              return Container(
                height: height,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: colors.shadow.withValues(alpha: dark ? .20 : .10),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: colors.primary.withValues(alpha: .04),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeSemantics(
                        child: Image.asset(
                          'assets/art/discovery_coast.png',
                          fit: BoxFit.cover,
                          alignment: Alignment.centerRight,
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            stops: const [0, .37, .69, 1],
                            colors: [
                              colors.surfaceContainerLowest.withValues(
                                alpha: dark ? .98 : .97,
                              ),
                              colors.surfaceContainerLowest.withValues(
                                alpha: dark ? .95 : .87,
                              ),
                              colors.surfaceContainerLowest.withValues(
                                alpha: dark ? .66 : .14,
                              ),
                              colors.surfaceContainerLowest.withValues(
                                alpha: dark ? .45 : .02,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          narrow ? 22 : 38,
                          24,
                          narrow ? 18 : 44,
                          20,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: narrow ? 7 : 6,
                              child: _HeroCopy(
                                video: video,
                                narrow: narrow,
                                compact: compact,
                                onOpen: () => widget.onOpen(video),
                                onFavorite:
                                    widget.onFavorite == null
                                        ? null
                                        : () => widget.onFavorite!(video),
                                favorite:
                                    widget.isFavorite?.call(video) ?? false,
                                indicators: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (var i = 0; i < count; i++)
                                      Semantics(
                                        selected: i == selected,
                                        child: Tooltip(
                                          message:
                                              '推荐 ${i + 1}：${batch[i].title}',
                                          child: IconButton(
                                            onPressed: () => _select(i),
                                            constraints:
                                                const BoxConstraints.tightFor(
                                                  width: 32,
                                                  height: 36,
                                                ),
                                            padding: EdgeInsets.zero,
                                            icon: AnimatedContainer(
                                              duration:
                                                  MediaQuery.disableAnimationsOf(
                                                        context,
                                                      )
                                                      ? Duration.zero
                                                      : const Duration(
                                                        milliseconds: 180,
                                                      ),
                                              width: i == selected ? 24 : 7,
                                              height: 7,
                                              decoration: BoxDecoration(
                                                color:
                                                    i == selected
                                                        ? colors.primary
                                                        : colors.onSurface
                                                            .withValues(
                                                              alpha: .23,
                                                            ),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (candidates.length > count) ...[
                                      const SizedBox(width: 8),
                                      IconButton(
                                        tooltip: '换一批',
                                        onPressed: () {
                                          setState(() {
                                            _seen.addAll(_batch);
                                            var remaining =
                                                candidates
                                                    .where(
                                                      (work) =>
                                                          !_seen.contains(
                                                            work.id,
                                                          ),
                                                    )
                                                    .toList();
                                            if (remaining.isEmpty) {
                                              _seen.clear();
                                              remaining = candidates;
                                            }
                                            _batch =
                                                remaining
                                                    .take(_batchSize)
                                                    .map((work) => work.id)
                                                    .toList();
                                            _selection = 0;
                                          });
                                          _startRotation();
                                        },
                                        icon: const Icon(
                                          Icons.shuffle_rounded,
                                          size: 19,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(width: narrow ? 16 : 24),
                            Expanded(
                              flex: narrow ? 3 : 4,
                              child: Align(
                                alignment:
                                    narrow
                                        ? Alignment.centerRight
                                        : const Alignment(.30, 0),
                                child: Transform.rotate(
                                  angle: narrow ? 0 : .025,
                                  child: Container(
                                    constraints: BoxConstraints(
                                      maxHeight: narrow ? 170 : height - 58,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: .28,
                                          ),
                                          blurRadius: 24,
                                          offset: const Offset(0, 13),
                                        ),
                                      ],
                                    ),
                                    child: AspectRatio(
                                      aspectRatio: 2 / 3,
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: ExcludeSemantics(
                                          child: BangumiImage(
                                            key: ValueKey(video.id),
                                            imageUrl:
                                                discoveryCoverUrl(video.cover)!,
                                            fit: BoxFit.contain,
                                            placeholder:
                                                (_, __) => ColoredBox(
                                                  color:
                                                      colors
                                                          .surfaceContainerHigh,
                                                ),
                                            errorWidget: (_, __, ___) {
                                              _markFailed(
                                                discoveryCoverUrl(video.cover)!,
                                              );
                                              return const SizedBox.shrink();
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: colors.surfaceContainerLowest.withValues(
                                alpha: dark ? .17 : .8,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _HeroCopy extends StatelessWidget {
  const _HeroCopy({
    required this.video,
    required this.narrow,
    required this.compact,
    required this.onOpen,
    required this.indicators,
    required this.favorite,
    this.onFavorite,
  });
  final VideoModel video;
  final bool narrow;
  final bool compact;
  final VoidCallback onOpen;
  final VoidCallback? onFavorite;
  final bool favorite;
  final Widget indicators;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final metadata = [
      if (video.year?.isNotEmpty == true) video.year!,
      ...(video.genre ?? '')
          .split(RegExp(r'[、，,]'))
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .take(3),
    ].join(' · ');
    final summary =
        video.description?.trim().replaceAll(RegExp(r'\s+'), ' ') ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Text(
              video.airDate == null
                  ? '片库推荐'
                  : video.airDate!.isBefore(seasonBounds(DateTime.now()).start)
                  ? '近期推荐'
                  : '当季推荐',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.primary,
              ),
            ),
            if (video.rating case final score? when score > 0) ...[
              const SizedBox(width: 14),
              Icon(Icons.star_rounded, size: 15, color: colors.primary),
              const SizedBox(width: 4),
              Text(
                score.toStringAsFixed(1),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.primary,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Text(
          video.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontSize:
                narrow
                    ? 27
                    : compact
                    ? 36
                    : 42,
            fontWeight: FontWeight.w800,
            height: 1.18,
            color: colors.onSurface,
          ),
        ),
        if (metadata.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            metadata,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        if (summary.isNotEmpty && !narrow) ...[
          const SizedBox(height: 16),
          Text(
            summary,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurface,
              height: 1.65,
            ),
          ),
        ],
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.arrow_outward_rounded, size: 18),
              label: const Text('查看详情'),
            ),
            if (onFavorite != null)
              OutlinedButton.icon(
                onPressed: onFavorite,
                icon: Icon(
                  favorite
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  size: 18,
                ),
                label: Text(favorite ? '已收藏' : '收藏'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: colors.surfaceContainerLowest.withValues(
                    alpha: .8,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        indicators,
      ],
    );
  }
}
