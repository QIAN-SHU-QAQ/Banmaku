import '../../models/video_model.dart';

/// Broadcast numbers identify regular episodes, never a playlist position.
int? broadcastEpisodeIndex(List<EpisodeModel> episodes, int number) {
  final matches = <int>[];
  for (var i = 0; i < episodes.length; i++) {
    final title = episodes[i].title.trim();
    final match = RegExp(r'^(?:第\s*)?(\d+)\s*(?:集|话|話)?$').firstMatch(title);
    if (match != null && int.tryParse(match[1]!) == number) matches.add(i);
  }
  return matches.length == 1 ? matches.single : null;
}
