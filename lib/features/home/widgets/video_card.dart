import 'package:flutter/material.dart';
import '../../../models/video_model.dart';
import '../../../shared/widgets/poster_card.dart';

class VideoCard extends StatelessWidget {
  final VideoModel video;
  final VoidCallback? onTap;
  final VoidCallback? onPlay;
  final bool showSource;
  final bool raised;

  const VideoCard({
    super.key,
    required this.video,
    this.onTap,
    this.onPlay,
    this.showSource = false,
    this.raised = false,
  });

  @override
  Widget build(BuildContext context) {
    final card = PosterCard(
      video: video,
      onTap: onTap,
      onPlay: onPlay,
      showSource: showSource,
    );
    if (!raised) return card;
    final colors = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: 4,
          right: 4,
          top: 4,
          bottom: PosterCard.captionHeight(context) + 4,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              boxShadow: [
                BoxShadow(
                  color: colors.shadow.withValues(
                    alpha: colors.brightness == Brightness.dark ? .24 : .12,
                  ),
                  blurRadius: 12,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
          ),
        ),
        card,
      ],
    );
  }
}
