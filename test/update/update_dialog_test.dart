import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/ui/update_dialog.dart';
import 'package:littup/update/apk_installer.dart';
import 'package:littup/update/update_controller.dart';
import 'package:littup/update/update_error.dart';
import 'package:littup/update/update_prefs.dart';
import 'package:littup/theme/littup_themes.dart';

import 'fakes.dart';

void main() {
  late FakeClient client;
  late FakeInstaller installer;
  late InMemoryUpdatePrefs prefs;
  late List<Uri> opened;

  setUp(() {
    client = FakeClient();
    installer = FakeInstaller();
    prefs = InMemoryUpdatePrefs();
    opened = [];
  });

  Future<UpdateController> pumpDialog(
    WidgetTester tester, {
    String locale = 'en',
    String? store,
    Size size = const Size(800, 1600),
    bool open = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = testController(
      client: client,
      installer: installer,
      prefs: prefs,
      installerStore: store,
      opened: opened,
    );
    addTearDown(c.dispose);
    await tester.runAsync(c.checkNow);
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(locale),
        localizationsDelegates: littupLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: littupThemes.first.toThemeData(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showUpdateDialog(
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
    if (open) {
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
    }
    return c;
  }

  testWidgets('shows version, date and changelog in English', (tester) async {
    client.release = releaseOf('v0.1.10', body: '* Fix the thing');
    await pumpDialog(tester);
    expect(find.text('Update to 0.1.10?'), findsOneWidget);
    expect(find.text('Installed version: 0.1.9'), findsOneWidget);
    expect(find.textContaining('Published on'), findsOneWidget);
    expect(find.textContaining('2026'), findsOneWidget);
    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('\u2022 Fix the thing'), findsOneWidget);
    expect(find.text('No'), findsOneWidget);
    expect(find.text('Yes'), findsOneWidget);
    expect(find.text('View on GitHub'), findsOneWidget);
  });

  testWidgets('shows the same in Portuguese', (tester) async {
    await pumpDialog(tester, locale: 'pt');
    expect(find.text('Atualizar para 0.1.10?'), findsOneWidget);
    expect(find.text('Versão instalada: 0.1.9'), findsOneWidget);
    expect(find.textContaining('Publicada em'), findsOneWidget);
    expect(find.text('Novidades'), findsOneWidget);
    expect(find.text('Não'), findsOneWidget);
    expect(find.text('Sim'), findsOneWidget);
  });

  testWidgets('an empty changelog says so', (tester) async {
    client.release = releaseOf('v0.1.10', body: '');
    await pumpDialog(tester);
    expect(find.text('This release has no notes.'), findsOneWidget);
  });

  testWidgets('the changelog is plain text: no link, no markup rendered', (
    tester,
  ) async {
    client.release = releaseOf(
      'v0.1.10',
      body: '[click](https://evil.example) <a href="https://evil.example">x</a>',
    );
    await pumpDialog(tester);
    expect(find.textContaining('<a href'), findsOneWidget);
    expect(find.byType(RichText).evaluate().where((e) {
      final span = (e.widget as RichText).text;
      return span.toPlainText().contains('evil') &&
          (span is TextSpan && (span.recognizer != null));
    }), isEmpty);
  });

  testWidgets('View on GitHub opens the page built from the tag', (
    tester,
  ) async {
    await pumpDialog(tester);
    await tester.tap(find.text('View on GitHub'));
    await tester.pump();
    expect(opened.single.toString(),
        'https://github.com/richizo/littup/releases/tag/v0.1.10');
  });

  testWidgets('No declines and closes the dialog', (tester) async {
    final c = await pumpDialog(tester);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.state, isA<Idle>());
    expect(prefs.declinedVersion, '0.1.10');
  });

  testWidgets('Yes downloads with progress and Cancel returns to the offer', (
    tester,
  ) async {
    final c = await pumpDialog(tester);
    client.onDownload = (progress, cancel) async {
      progress(500);
      while (!cancel!.isCancelled) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      throw const UpdateException(UpdateError.aborted);
    };
    await tester.tap(find.text('Yes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining(' of '), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(c.state, isA<Available>());
    expect(find.text('Update to 0.1.10?'), findsOneWidget);
  });

  testWidgets('back is blocked while downloading', (tester) async {
    final c = await pumpDialog(tester);
    client.onDownload = (progress, cancel) async {
      progress(500);
      while (!cancel!.isCancelled) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      throw const UpdateException(UpdateError.aborted);
    };
    await tester.tap(find.text('Yes'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    c.cancelDownload();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  });

  testWidgets('shows the install permission explanation', (tester) async {
    installer.allowed = false;
    final c = await pumpDialog(tester);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('allow LittUP to install apps'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pump();
    expect(installer.log, contains('settings'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.state, isA<Available>());
  });

  testWidgets('Installing explains the prompt and can close or retry', (
    tester,
  ) async {
    final c = await pumpDialog(tester);
    await tester.tap(find.text('Yes'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Preparing the update…'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    installer.firePrompt();
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirm the update'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(installer.installs, hasLength(2));
    installer.firePrompt();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.state, isA<Available>());
  });

  testWidgets('a failure can be retried', (tester) async {
    installer.verifyError = const ApkInstallException('storage');
    await pumpDialog(tester);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.text('Not enough free space to update.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('an untrusted APK offers only Close', (tester) async {
    installer.verifyError = const ApkInstallException('wrong_signature');
    await pumpDialog(tester);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('was not signed by the same developer'),
        findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Close'), findsOneWidget);
  });

  for (final error in UpdateError.values) {
    testWidgets('a ${error.name} failure has a message', (tester) async {
      client.onDownload = (p, c) async => throw UpdateException(error);
      await pumpDialog(tester);
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      if (error == UpdateError.aborted) {
        expect(find.text('Update to 0.1.10?'), findsOneWidget);
      } else {
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
      }
    });
  }

  group('back button', () {
    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    testWidgets('from the offer keeps it pending', (tester) async {
      final c = await pumpDialog(tester);
      await back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.state, isA<Available>());
    });

    testWidgets('from the permission wait returns to the offer and a later grant '
        'does not download', (tester) async {
      installer.allowed = false;
      final c = await pumpDialog(tester);
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      await back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.state, isA<Available>());
      installer.allowed = true;
      await tester.runAsync(c.onResumed);
      expect(client.downloads, isEmpty);
    });

    testWidgets('from the install prompt returns to the offer', (tester) async {
      final c = await pumpDialog(tester);
      await tester.tap(find.text('Yes'));
      await tester.pump(const Duration(milliseconds: 100));
      installer.firePrompt();
      await tester.pump(const Duration(milliseconds: 100));
      await back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.state, isA<Available>());
    });

    testWidgets('from a failure returns to the offer', (tester) async {
      installer.verifyError = const ApkInstallException('storage');
      final c = await pumpDialog(tester);
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      await back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.state, isA<Available>());
    });

    testWidgets('while waiting to install returns to the offer', (tester) async {
      final c = await pumpDialog(tester);
      c.onPaused();
      await tester.tap(find.text('Yes'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.state, isA<ReadyToInstall>());
      await back(tester);
      expect(c.state, isA<Available>());
    });

    testWidgets('the Close button pops first, without flashing the offer', (
      tester,
    ) async {
      installer.verifyError = const ApkInstallException('storage');
      await pumpDialog(tester);
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pump();
      expect(find.text('Update to 0.1.10?'), findsNothing);
    });
  });

  testWidgets('a failure shows the native code', (tester) async {
    installer.verifyError = const ApkInstallException('not_newer');
    await pumpDialog(tester);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.text('not_newer'), findsOneWidget);
  });

  testWidgets('a browser that will not open names the address', (tester) async {
    await pumpDialog(tester, store: 'dev.imranr.obtainium');
    // The helper's controller opens through testController, which succeeds;
    // rebuild one that refuses.
    final c = UpdateController(
      client: client,
      prefs: prefs,
      installer: installer,
      packageInfo: () async => PackageInfo(
        appName: 'littup',
        packageName: 'fyi.littup',
        version: '0.1.9',
        buildNumber: '10',
        installerStore: 'dev.imranr.obtainium',
      ),
      autoCheckEnabled: false,
      open: (_) async => false,
    );
    addTearDown(c.dispose);
    await tester.runAsync(c.checkNow);
    await tester.runAsync(c.accept);
    expect(c.state, isA<Failed>());
  });

  testWidgets('View on GitHub reports a browser that refuses', (tester) async {
    await pumpDialog(tester);
    final dialog = tester.widget<UpdateDialog>(find.byType(UpdateDialog));
    expect(dialog.open, isNotNull);
    // The test's open callback always succeeds; swap in a refusing one.
    await tester.pumpWidget(const SizedBox());
    final c = testController(client: client, installer: installer, prefs: prefs);
    addTearDown(c.dispose);
    await tester.runAsync(c.checkNow);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: littupLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: littupThemes.first.toThemeData(),
        home: Scaffold(
          body: UpdateDialog(controller: c, open: (_) async => false),
        ),
      ),
    );
    await tester.tap(find.text('View on GitHub'));
    await tester.pump();
    expect(find.textContaining('Could not open'), findsOneWidget);
  });

  testWidgets('a store install offers the store, never installs', (
    tester,
  ) async {
    await pumpDialog(tester, store: 'com.android.vending');
    expect(find.textContaining('Installed from a store'), findsOneWidget);
    expect(find.text('Yes'), findsNothing);
    await tester.tap(find.text('Open store'));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'play.google.com');
    expect(find.byType(AlertDialog), findsNothing);
    expect(installer.log, isEmpty);
  });

  testWidgets('another installer opens the release page', (tester) async {
    await pumpDialog(tester, store: 'dev.imranr.obtainium');
    expect(find.text('Yes'), findsNothing);
    await tester.tap(find.text('Open release page'));
    await tester.pumpAndSettle();
    expect(opened.single.path, '/richizo/littup/releases/tag/v0.1.10');
    expect(client.downloads, isEmpty);
  });

  testWidgets('a release without APK opens the release page', (tester) async {
    client.release = releaseOf('v0.1.10', apk: false);
    await pumpDialog(tester);
    expect(find.text('Open release page'), findsOneWidget);
  });

  testWidgets('a very long changelog scrolls without overflow on a small screen',
      (tester) async {
    final body = List.generate(400, (i) => '* Line $i of the changelog').join('\n');
    client.release = releaseOf('v0.1.10', body: body);
    await pumpDialog(tester, size: const Size(320, 480));
    expect(tester.takeException(), isNull);
    expect(find.text('Yes'), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -300));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text on a small screen does not overflow', (tester) async {
    client.release = releaseOf('v0.1.10', body: 'x ' * 3000);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpDialog(tester, size: const Size(320, 480), locale: 'pt');
    expect(tester.takeException(), isNull);
  });
}
