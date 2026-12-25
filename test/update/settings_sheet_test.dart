import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/l10n/locale_preference.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/settings_sheet.dart';
import 'package:littup/update/update_controller.dart';
import 'package:littup/update/update_error.dart';

import 'fakes.dart';

void main() {
  late FakeClient client;
  late FlakyPrefs prefs;
  late List<Uri> opened;

  setUp(() {
    client = FakeClient();
    prefs = FlakyPrefs();
    opened = [];
  });

  Future<UpdateController> pumpSheet(
    WidgetTester tester, {
    String? store,
    String locale = 'en',
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = testController(
      client: client,
      prefs: prefs,
      installerStore: store,
      opened: opened,
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(locale),
        localizationsDelegates: littupLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: littupThemes.first.toThemeData(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showSettingsSheet(
                context,
                c,
                open: (uri) async {
                  opened.add(uri);
                  return true;
                },
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('shows the version and the switch, on by default', (
    tester,
  ) async {
    await pumpSheet(tester);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Installed version: 0.1.9'), findsOneWidget);
    expect(find.text('Check for updates automatically'), findsOneWidget);
    expect(find.text('One completed check per day; failed attempts may be retried.'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
  });

  testWidgets('the switch persists the choice', (tester) async {
    await pumpSheet(tester);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(prefs.auto, isFalse);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(prefs.auto, isTrue);
  });

  testWidgets('reads the saved choice', (tester) async {
    prefs.auto = false;
    await pumpSheet(tester);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
  });

  testWidgets('a store install has no switch but still checks by hand', (
    tester,
  ) async {
    await pumpSheet(tester, store: 'com.android.vending');
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.textContaining('Installed from a store'), findsOneWidget);
    expect(find.text('Check for updates now'), findsOneWidget);
  });

  testWidgets('manual check shows the offer and opens the dialog', (
    tester,
  ) async {
    await pumpSheet(tester);
    await tester.tap(find.text('Check for updates now'));
    await tester.pumpAndSettle();
    expect(client.fetches, 1);
    expect(find.text('Version 0.1.10 is available'), findsOneWidget);
    await tester.tap(find.text('Version 0.1.10 is available'));
    await tester.pumpAndSettle();
    expect(find.text('Update to 0.1.10?'), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(prefs.declinedVersion, '0.1.10');
  });

  testWidgets('says when already up to date, then forgets it on close', (
    tester,
  ) async {
    client.release = releaseOf('v0.1.9');
    final c = await pumpSheet(tester);
    await tester.tap(find.text('Check for updates now'));
    await tester.pumpAndSettle();
    expect(find.text('You have the latest version.'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(c.state, isA<Idle>());
  });

  testWidgets('shows the checking indicator while waiting', (tester) async {
    final c = await pumpSheet(tester);
    client.release = releaseOf('v0.1.9');
    final gate = client.fetchGate = Completer<void>();
    final future = c.checkNow();
    await tester.pump();
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    gate.complete();
    await future;
    await tester.pumpAndSettle();
  });

  testWidgets('shows the failure on the row, in Portuguese', (tester) async {
    client.onFetch = () => const UpdateException(UpdateError.offline);
    await pumpSheet(tester, locale: 'pt');
    await tester.tap(find.text('Buscar atualização agora'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Não foi possível acessar o GitHub'),
        findsOneWidget);
  });

  testWidgets('a switch that cannot be saved goes back and says so', (
    tester,
  ) async {
    await pumpSheet(tester);
    prefs.failWrites = true;
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    expect(find.text('Could not save this setting.'), findsOneWidget);
    expect(prefs.auto, isTrue);
  });

  testWidgets('unreadable preferences never show the switch as on', (
    tester,
  ) async {
    prefs.failReads = true;
    await pumpSheet(tester);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
  });

  testWidgets('shows when the last check completed', (tester) async {
    prefs.success = DateTime.utc(2026, 12, 20, 15, 30);
    await pumpSheet(tester);
    expect(find.textContaining('Last checked:'), findsOneWidget);
    expect(find.textContaining('2026'), findsOneWidget);
  });

  testWidgets('a manual check that finds a version opens the dialog directly',
      (tester) async {
    await pumpSheet(tester);
    await tester.tap(find.text('Check for updates now'));
    await tester.pumpAndSettle();
    expect(find.text('Update to 0.1.10?'), findsOneWidget);
  });

  testWidgets('tapping with a pending offer in any state reopens the dialog', (
    tester,
  ) async {
    final c = await pumpSheet(tester);
    await c.checkNow();
    await tester.pump();
    await tester.runAsync(() async {
      c.onPaused();
      await c.accept();
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.state, isA<ReadyToInstall>());
    await tester.tap(find.text('Version 0.1.10 is available'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('a small screen scrolls the sheet', (tester) async {
    tester.view.physicalSize = const Size(320, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = testController(client: client, prefs: prefs);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: littupLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: littupThemes.first.toThemeData(),
        home: Scaffold(body: SizedBox(height: 200, child: SettingsSheet(controller: c))),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the language buttons switch the saved language', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    localeNotifier.value = null;
    addTearDown(() => localeNotifier.value = null);
    await pumpSheet(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Português'));
    await tester.pumpAndSettle();
    expect(localeNotifier.value, const Locale('pt'));
    expect(await const FlutterSecureStorage().read(key: 'ui.locale'), 'pt');

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(localeNotifier.value, const Locale('en'));

    await tester.tap(find.text('System default'));
    await tester.pumpAndSettle();
    expect(localeNotifier.value, isNull);
  });
}
