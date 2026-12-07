import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';

void main() {
  group('splitArtistNames', () {
    test('splits the separators used by Chinese providers', () {
      expect(splitArtistNames('张艺兴;火风'), ['张艺兴', '火风']);
      expect(splitArtistNames('GAI周延 / 王以太'), ['GAI周延', '王以太']);
      expect(splitArtistNames('A、B，C'), ['A', 'B', 'C']);
      expect(splitArtistNames('A；B｜C'), ['A', 'B', 'C']);
    });

    test('splits feat. and ft. markers', () {
      expect(splitArtistNames('A feat. B'), ['A', 'B']);
      expect(splitArtistNames('A ft. B'), ['A', 'B']);
      expect(splitArtistNames('A Featuring B'), ['A', 'B']);
    });

    test('splits compact ampersands but keeps spaced band names', () {
      expect(splitArtistNames('张韶涵&潘玮柏'), ['张韶涵', '潘玮柏']);
      expect(splitArtistNames('A＆B'), ['A', 'B']);
      expect(splitArtistNames('Simon & Garfunkel'), ['Simon & Garfunkel']);
      expect(splitArtistNames('Simon and Garfunkel'), ['Simon and Garfunkel']);
    });

    test('keeps a single name intact', () {
      expect(splitArtistNames('冯沁苑(买辣椒也用券)'), ['冯沁苑(买辣椒也用券)']);
      expect(splitArtistNames('Simon & Garfunkel'), ['Simon & Garfunkel']);
    });

    test('drops empty segments', () {
      expect(splitArtistNames(''), isEmpty);
      expect(splitArtistNames('   '), isEmpty);
      expect(splitArtistNames('A;;B'), ['A', 'B']);
    });
  });
}
