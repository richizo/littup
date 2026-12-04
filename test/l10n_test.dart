import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/main.dart';

Set<String> keys(String language) =>
    (jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync())
            as Map<String, dynamic>)
        .keys
        .where((key) => !key.startsWith('@'))
        .toSet();

void main() {
  test('every English message has a Portuguese translation', () {
    expect(keys('pt'), keys('en'));
  });

  for (final (locale, title) in [
    (const Locale('pt', 'BR'), 'Suas máquinas'),
    (const Locale('en', 'US'), 'Your machines'),
    (const Locale('fr', 'FR'), 'Your machines'),
  ]) {
    testWidgets('a $locale device reads "$title"', (tester) async {
      tester.platformDispatcher.localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);

      await tester.pumpWidget(const LittupApp());
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(find.text(title), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
