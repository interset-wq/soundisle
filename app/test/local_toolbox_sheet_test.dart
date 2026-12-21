import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/tools_service.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/local_toolbox_sheet.dart';

void main() {
  test('localToolboxPaths prefers extra path and skips blanks', () {
    final songs = [
      const Song(
        id: 'local:/music/a.mp3',
        source: 'local',
        name: 'A',
        artist: 'X',
        link: '/music/a.mp3',
        extra: {'path': '/music/a.mp3'},
      ),
      const Song(
        id: 'local:/music/b.mp3',
        source: 'local',
        name: 'B',
        artist: 'X',
        link: '/music/b.mp3',
      ),
      const Song(
        id: 'local:',
        source: 'local',
        name: 'C',
        artist: 'X',
      ),
    ];
    expect(localToolboxPaths(songs), ['/music/a.mp3', '/music/b.mp3']);
  });

  testWidgets('sheet routes the chosen files to a toolbox tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tools = ToolsService(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    addTearDown(tools.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: tools,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showLocalToolboxSheet(context, [
                    '/music/a.mp3',
                    '/music/b.flac',
                  ]),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('用工具箱处理'), findsOneWidget);
    expect(find.text('已选 2 首本地歌曲'), findsOneWidget);
    expect(find.text('一次只能剪辑一个文件'), findsOneWidget);

    await tester.tap(find.text('剪辑'));
    await tester.pumpAndSettle();
    expect(tools.openRequest, isNull, reason: 'trim is disabled for batches');

    await tester.tap(find.text('格式转换'));
    await tester.pumpAndSettle();
    expect(find.text('用工具箱处理'), findsNothing);
    expect(tools.openRequest, isNotNull);
    expect(tools.openRequest!.tab, 0);
    expect(tools.openRequest!.paths, ['/music/a.mp3', '/music/b.flac']);

    final firstToken = tools.openRequest!.token;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编码修复'));
    await tester.pumpAndSettle();
    expect(tools.openRequest!.tab, 1);
    expect(tools.openRequest!.token, greaterThan(firstToken));
  });
}
