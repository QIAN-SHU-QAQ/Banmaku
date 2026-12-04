import 'package:flutter_test/flutter_test.dart';
import 'package:banmaku/core/utils/history_resume.dart';
import 'package:banmaku/models/video_model.dart';

void main() {
  EpisodeModel episode(String title) => EpisodeModel(
    id: 'ep_1',
    title: title,
    url: 'https://example.test/$title',
  );
  test(
    'source switch matches unique episode labels after source list reordering',
    () {
      expect(
        matchSourceSwitchEpisode(episode('第 02 集'), [
          episode('第03集'),
          episode('02'),
        ]),
        1,
      );
    },
  );
  test('source switch rejects duplicated or unrelated episode labels', () {
    expect(
      matchSourceSwitchEpisode(episode('第2集'), [
        episode('02'),
        episode('第02集'),
      ]),
      isNull,
    );
    expect(matchSourceSwitchEpisode(episode('第2集'), [episode('第3集')]), isNull);
    expect(matchSourceSwitchEpisode(episode(''), [episode('')]), isNull);
  });
  test('source switch never guesses by generated episode id or list index', () {
    expect(matchSourceSwitchEpisode(episode('正片上'), [episode('正片下')]), isNull);
    expect(matchSourceSwitchEpisode(episode('特别篇'), [episode('特别篇')]), 0);
  });
}
