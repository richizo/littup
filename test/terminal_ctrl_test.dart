import 'package:flutter_test/flutter_test.dart';

import 'package:littup/ui/terminal_screen.dart';

void main() {
  test('applyCtrl armed once sends control and disarms', () {
    final r = applyCtrl('c', armed: true, locked: false);
    expect(r.bytes, [0x03]);
    expect(r.armed, isFalse);
  });

  test('applyCtrl locked stays locked', () {
    final r = applyCtrl('c', armed: false, locked: true);
    expect(r.bytes, [0x03]);
    expect(r.armed, isFalse);
  });

  test('applyCtrl locked with unknown state stays locked', () {
    final r = applyCtrl('c', armed: true, locked: true);
    expect(r.bytes, [0x03]);
  });

  test('applyCtrl non-letter disarms once but not locked', () {
    final once = applyCtrl('1', armed: true, locked: false);
    expect(once.armed, isFalse);
    final locked = applyCtrl('1', armed: false, locked: true);
    expect(locked.armed, isFalse);
  });
}
