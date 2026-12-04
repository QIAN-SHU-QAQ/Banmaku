import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:banmaku/services/database_service.dart';
import 'package:banmaku/models/video_model.dart';
import 'package:banmaku/models/history_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseService db;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = DatabaseService()..resetForTest();
    await db.init();
    for (final entry in [
      ('modu:1', 0, 240, 1),
      ('feifan:2', 1, 531, 2),
      ('other:3', 8, 600, 3),
    ]) {
      await db.saveHistory(
        HistoryItem(
          videoId: entry.$1,
          title: '同名动画',
          episodeIndex: entry.$2,
          position: Duration(seconds: entry.$3),
          watchedAt: DateTime(2026, 12, 4, entry.$4),
        ),
      );
    }
  });
  tearDown(() => db.resetForTest());
  test('继续观看选取已验证片源集合中最新的记录，不受当前所选来源限制', () {
    final latest = db.latestHistoryForVersions([
      VideoModel(id: 'modu:1', title: '同名动画'),
      VideoModel(id: 'feifan:2', title: '同名动画'),
    ]);
    expect(latest?.videoId, 'feifan:2');
    expect(latest?.episodeIndex, 1);
    expect(latest?.position.inSeconds, 531);
  });
  test('同名但不在已验证集合内的作品不参与续播', () {
    expect(
      db.latestHistoryForVersions([
        VideoModel(id: 'modu:1', title: '同名动画'),
      ])?.videoId,
      'modu:1',
    );
    expect(db.latestHistoryForVersions([]), isNull);
  });
}
