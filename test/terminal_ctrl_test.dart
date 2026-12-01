import 'package:flutter_test/flutter_test.dart';

import 'package:littup/ui/terminal_screen.dart';

void main() {
  test('ctrl sticky transforms single letter to control byte', () {
    expect(ctrlByteFor('c'), 0x03);
    expect(ctrlByteFor('a'), 0x01);
    expect(ctrlByteFor('z'), 0x1A);
  });

  test('ctrl sticky ignores non-letters', () {
    expect(ctrlByteFor('1'), isNull);
    expect(ctrlByteFor(''), isNull);
    expect(ctrlByteFor('ab'), isNull);
  });
}
