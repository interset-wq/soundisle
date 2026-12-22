import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/page_scaffold.dart';

void main() {
  testWidgets('scrollHeader lets the heading scroll away above a list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: PageScaffold(
          title: '标题',
          subtitle: '说明文字',
          toolbar: const Text('筛选'),
          scrollHeader: true,
          child: ListView.builder(
            itemCount: 40,
            itemExtent: 52,
            itemBuilder: (context, index) => Text('行 $index'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('标题').hitTestable(), findsOneWidget);
    expect(find.text('筛选').hitTestable(), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -320));
    await tester.pumpAndSettle();

    expect(find.text('标题').hitTestable(), findsNothing);
    expect(find.text('筛选').hitTestable(), findsNothing);
    expect(find.text('行 12').hitTestable(), findsOneWidget);
  });
}
