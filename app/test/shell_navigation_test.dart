import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/shell_navigation.dart';

void main() {
  test('phone bottom bar keeps the toolbox in the fifth slot', () {
    expect(phoneTabOrder, [0, 3, 1, 2, 4]);
    expect(phoneNavSlot(0), 0); // 榜单
    expect(phoneNavSlot(3), 1); // 歌单
    expect(phoneNavSlot(1), 2); // 我的
    expect(phoneNavSlot(2), 3); // 设置
    // 工具 is destination 4; it used to clamp to 3 and highlight 设置.
    expect(phoneNavSlot(4), 4);
    expect(phoneNavSlot(99), 0);
    for (final page in phoneTabOrder) {
      expect(phoneTabOrder[phoneNavSlot(page)], page);
    }
  });
}
