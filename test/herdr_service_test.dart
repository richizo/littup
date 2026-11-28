import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';

void main() {
  test('Herdr default shortcuts', () {
    expect(HerdrShortcuts.defaults['newTab'], 'C-b c');
    expect(HerdrPrefix().chord, 'C-b');
  });
}
