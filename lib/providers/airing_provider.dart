import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';

import '../features/schedule/airing_schedule.dart';

final airingBindingsVersionProvider = StateProvider<int>((ref) => 0);

typedef AiringWeek = ({List<AiringEpisode> episodes, DateTime? cachedAt});

final weeklyAiringProvider = FutureProvider.autoDispose<AiringWeek>((
  ref,
) async {
  final now = DateTime.now();
  final start = DateTime(now.year, now.month, now.day - 7);
  final token = CancelToken();
  ref.onDispose(() => token.cancel('停止读取放送安排'));
  final repository = AiringScheduleRepository();
  final episodes = await repository.load(
    start,
    DateTime(now.year, now.month, now.day + 7),
    cancelToken: token,
  );
  return (episodes: episodes, cachedAt: repository.cachedAt);
});
