import 'package:shared_preferences/shared_preferences.dart';

const _prefix = 'local_playback_position_v1.';

Future<int> localPlaybackStart(String downloadId) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getInt('$_prefix$downloadId') ?? 0;
}

Future<void> saveLocalPlaybackPosition(
  String downloadId,
  Duration position,
) async {
  final prefs = await SharedPreferences.getInstance();
  final key = '$_prefix$downloadId';
  final seconds = position.inSeconds;
  if (prefs.getInt(key) != seconds) await prefs.setInt(key, seconds);
}
