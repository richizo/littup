import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/hosts/host_repository.dart';
import 'package:littup/main.dart';
import 'package:littup/update/update_controller.dart';

import 'fakes.dart';

void main() {
  late FakeClient client;
  late FlakyPrefs prefs;
  late DateTime clock;

  setUp(() {
    client = FakeClient();
    prefs = FlakyPrefs();
    clock = DateTime.utc(2026, 12, 24, 12);
    prefs.last = clock.subtract(const Duration(days: 2));
    PackageInfo.setMockInitialValues(
      appName: 'littup',
      packageName: 'fyi.littup',
      version: '0.1.9',
      buildNumber: '10',
      buildSignature: '',
    );
  });

  UpdateController controller() => testController(
    client: client,
    prefs: prefs,
    auto: true,
    now: () => clock,
  );

  Future<void> launch(WidgetTester tester, UpdateController c) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      LittupApp(repository: InMemoryHostRepository(), updates: c),
    );
    await tester.pump();
  }

  testWidgets('an automatic offer opens the dialog on the home screen', (
    tester,
  ) async {
    final c = controller();
    await launch(tester, c);
    await tester.pumpAndSettle();
    expect(client.fetches, 1);
    expect(find.text('Update to 0.1.10?'), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('the dialog waits while another route is on top, then opens', (
    tester,
  ) async {
    final c = controller();
    final gate = client.fetchGate = Completer<void>();
    await launch(tester, c);
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('other')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(c.state, isA<Available>());
    expect(find.byType(AlertDialog), findsNothing);

    Navigator.of(tester.element(find.text('other'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Update to 0.1.10?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('a dialog closed with back is not reopened by the same tag', (
    tester,
  ) async {
    final c = controller();
    await launch(tester, c);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    c.onPaused();
    await tester.runAsync(c.onResumed);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('the settings icon opens the sheet with the pending offer', (
    tester,
  ) async {
    final c = controller();
    await launch(tester, c);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Check for updates automatically'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.text('Version 0.1.10 is available'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('no switch on the home screen itself', (tester) async {
    await launch(tester, testController(client: client));
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
