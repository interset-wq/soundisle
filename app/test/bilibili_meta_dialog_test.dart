import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/ui/widgets/bilibili_meta_dialog.dart';

void main() {
  testWidgets('Bilibili download asks for real song metadata', (tester) async {
    const song = Song(
      id: 'BV1xx411c7mD',
      name: '【4K Hi-Res】稻香-周杰伦',
      artist: '如歌如梦',
      source: 'bilibili',
      extra: {'needs_metadata': 'true'},
    );
    Song? edited;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  edited = await showBilibiliMetaEditor(context, song);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('完善歌曲信息'), findsOneWidget);

    // Saving the untouched video title must be rejected.
    await tester.tap(find.text('保存并下载'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请先修改'), findsOneWidget);
    expect(edited, isNull);

    await tester.enterText(find.byType(TextField).at(0), '稻香');
    await tester.enterText(find.byType(TextField).at(1), '周杰伦');
    await tester.enterText(find.byType(TextField).at(2), '魔杰座');
    await tester.tap(find.text('保存并下载'));
    await tester.pumpAndSettle();

    expect(edited, isNotNull);
    expect(edited!.name, '稻香');
    expect(edited!.artist, '周杰伦');
    expect(edited!.album, '魔杰座');
    expect(edited!.extra['meta_confirmed'], 'true');
    expect(edited!.id, song.id);
    expect(edited!.source, 'bilibili');
  });
}
