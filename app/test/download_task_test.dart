import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';

void main() {
  test('download task keeps the actual fallback source', () {
    final task = DownloadTask.fromJson({
      'id': 'dl_1',
      'name': '七里香',
      'artist': '周杰伦',
      'source': 'kugou',
      'status': 'done',
      'fallback': true,
      'actualSource': 'kuwo',
      'actualName': '七里香',
      'actualArtist': '周杰伦',
      'song': {'source': 'kugou', 'id': 'abc'},
    });

    expect(task.fallback, isTrue);
    expect(task.actualSource, 'kuwo');
    expect(task.actualName, '七里香');
    expect(task.actualArtist, '周杰伦');
    expect(task.songKey, 'kugou\u0000abc');
  });

  test('a normal download is not marked as fallback', () {
    final task = DownloadTask.fromJson({
      'id': 'dl_2',
      'name': '稻香',
      'status': 'done',
    });

    expect(task.fallback, isFalse);
    expect(task.actualSource, isEmpty);
  });
}
