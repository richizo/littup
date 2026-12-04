import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/main.dart';
import 'package:littup/ui/widgets/version_link.dart';

void main() {
  setUp(() => PackageInfo.setMockInitialValues(
        appName: 'littup',
        packageName: 'littup',
        version: '9.8.7',
        buildNumber: '1',
        buildSignature: '',
      ));

  Future<void> pump(WidgetTester tester, Future<bool> Function(Uri) open) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: VersionLink(open: open)),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the installed version and opens the project page', (
    tester,
  ) async {
    final opened = <Uri>[];
    await pump(tester, (url) async {
      opened.add(url);
      return true;
    });

    await tester.tap(find.text('littup 9.8.7'));
    await tester.pumpAndSettle();

    expect(opened, [Uri.parse('https://github.com/richizo/littup')]);
    expect(find.byType(SnackBar), findsNothing);
  });

  for (final failure in <String, Future<bool> Function(Uri)>{
    'refuses': (_) async => false,
    'throws': (_) async => throw StateError('no browser'),
  }.entries) {
    testWidgets('tells the user when the browser ${failure.key}', (
      tester,
    ) async {
      await pump(tester, failure.value);

      await tester.tap(find.text('littup 9.8.7'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Could not open'), findsOneWidget);
    });
  }

  testWidgets('the home screen shows the version', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const LittupApp());
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('littup 9.8.7'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
