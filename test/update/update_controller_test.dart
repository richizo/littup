import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/update/apk_installer.dart';
import 'package:littup/update/update_controller.dart';
import 'package:littup/update/update_error.dart';
import 'package:littup/update/update_prefs.dart';

import 'fakes.dart';

void main() {
  late DateTime clock;
  late FakeClient client;
  late FakeInstaller installer;
  late FlakyPrefs prefs;
  late List<Uri> opened;
  late bool openResult;
  String? installerStore;
  String installedVersion = '0.1.9';
  Object? packageInfoError;

  UpdateController make({bool auto = true}) => UpdateController(
    client: client,
    prefs: prefs,
    installer: installer,
    packageInfo: () async {
      if (packageInfoError != null) throw packageInfoError!;
      return PackageInfo(
        appName: 'littup',
        packageName: 'fyi.littup',
        version: installedVersion,
        buildNumber: '10',
        installerStore: installerStore,
      );
    },
    autoCheckEnabled: auto,
    now: () => clock,
    open: (uri) async {
      opened.add(uri);
      return openResult;
    },
  );

  setUp(() {
    clock = DateTime.utc(2026, 12, 24, 12);
    client = FakeClient();
    installer = FakeInstaller();
    prefs = FlakyPrefs();
    opened = [];
    openResult = true;
    installerStore = null;
    installedVersion = '0.1.9';
    packageInfoError = null;
  });

  Future<UpdateController> dueController({String? store}) async {
    installerStore = store;
    prefs.last = clock.subtract(const Duration(hours: 25));
    return make();
  }

  group('automatic check', () {
    test('first open only stamps the time', () async {
      final c = make();
      await c.autoCheck();
      expect(client.fetches, 0);
      expect(prefs.last, clock);
      expect(c.state, isA<Idle>());
    });

    test('23h59 is too early, 24h checks', () async {
      final c = make();
      prefs.last = clock.subtract(const Duration(hours: 23, minutes: 59));
      await c.autoCheck();
      expect(client.fetches, 0);
      prefs.last = clock.subtract(const Duration(hours: 24));
      await c.autoCheck();
      expect(client.fetches, 1);
      expect(c.state, isA<Available>());
      expect((c.state as Available).automatic, isTrue);
    });

    test('a stamp in the future counts as due', () async {
      final c = make();
      prefs.last = clock.add(const Duration(days: 3));
      await c.autoCheck();
      expect(client.fetches, 1);
    });

    test('does nothing when the controller disables auto checks', () async {
      final c = make(auto: false);
      prefs.last = DateTime.utc(2020);
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('does nothing when the switch is off', () async {
      final c = await dueController();
      prefs.auto = false;
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('unreadable prefs mean no check', () async {
      final c = await dueController();
      prefs.failReads = true;
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('unwritable prefs on first open do not break', () async {
      final c = make();
      prefs.failWrites = true;
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('unreadable package info means no check', () async {
      final c = await dueController();
      packageInfoError = MissingPluginException();
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('a malformed installed version means no check', () async {
      final c = await dueController();
      installedVersion = '0.1';
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('a store install never checks on its own', () async {
      final c = await dueController(store: 'com.android.vending');
      await c.autoCheck();
      expect(client.fetches, 0);
    });

    test('an unknown installer checks (opens the page on accept)', () async {
      final c = await dueController(store: 'dev.imranr.obtainium');
      await c.autoCheck();
      expect(client.fetches, 1);
    });

    test('a failed check stays silent, stamps only when GitHub answered',
        () async {
      final c = await dueController();
      client.onFetch = () =>
          const UpdateException(UpdateError.invalidResponse);
      await c.autoCheck();
      expect(c.state, isA<Idle>());
      expect(prefs.last, clock);
    });

    test('offline does not stamp and backs off for an hour', () async {
      final c = await dueController();
      final before = prefs.last;
      client.onFetch = () => const UpdateException(UpdateError.offline);
      await c.autoCheck();
      expect(prefs.last, before);
      expect(c.state, isA<Idle>());
      await c.autoCheck();
      clock = clock.add(const Duration(minutes: 59));
      await c.autoCheck();
      expect(client.fetches, 1);
      clock = clock.add(const Duration(minutes: 2));
      await c.autoCheck();
      expect(client.fetches, 2);
    });

    test('rate limiting blocks further automatic calls until it expires',
        () async {
      final c = await dueController();
      client.onFetch = () => UpdateException(
        UpdateError.rateLimited,
        retryAt: clock.add(const Duration(hours: 30)),
      );
      await c.autoCheck();
      expect(client.fetches, 1);
      clock = clock.add(const Duration(hours: 25));
      await c.autoCheck();
      expect(client.fetches, 1);
      clock = clock.add(const Duration(hours: 6));
      client.onFetch = null;
      await c.autoCheck();
      expect(client.fetches, 2);
    });

    test('up to date stays quiet', () async {
      final c = await dueController();
      client.release = releaseOf('v0.1.9');
      await c.autoCheck();
      expect(c.state, isA<Idle>());
      expect(prefs.last, clock);
    });

    test('an older tag offers nothing', () async {
      final c = await dueController();
      client.release = releaseOf('v0.1.8');
      await c.autoCheck();
      expect(c.state, isA<Idle>());
    });

    test('concurrent calls make one request', () async {
      final c = await dueController();
      await Future.wait([c.autoCheck(), c.autoCheck(), c.autoCheck()]);
      expect(client.fetches, 1);
    });

    test('no automatic check while an offer is pending', () async {
      final c = await dueController();
      await c.autoCheck();
      prefs.last = clock.subtract(const Duration(days: 2));
      await c.autoCheck();
      expect(client.fetches, 1);
    });

    test('a failing stamp write does not break the check', () async {
      final c = await dueController();
      prefs.failWrites = true;
      await c.autoCheck();
      expect(c.state, isA<Available>());
    });

    test('an unexpected error is swallowed', () async {
      final c = await dueController();
      client.onFetch = () => throw StateError('boom');
      await c.autoCheck();
      expect(c.state, isA<Idle>());
    });

    test('resume triggers a due check', () async {
      final c = await dueController();
      await c.onResumed();
      expect(client.fetches, 1);
    });
  });

  group('declining', () {
    test('silences that version for automatic checks only', () async {
      final c = await dueController();
      await c.autoCheck();
      await c.decline();
      expect(c.state, isA<Idle>());
      expect(prefs.declinedVersion, '0.1.10');

      prefs.last = clock.subtract(const Duration(days: 2));
      await c.autoCheck();
      expect(c.state, isA<Idle>());

      await c.checkNow();
      expect(c.state, isA<Available>());
      expect((c.state as Available).automatic, isFalse);
    });

    test('a newer version is offered again', () async {
      final c = await dueController();
      prefs.declinedVersion = '0.1.10';
      client.release = releaseOf('v0.1.11');
      await c.autoCheck();
      expect(c.state, isA<Available>());
    });

    test('an unreadable declined value still offers', () async {
      final c = await dueController();
      await c.init();
      // lastCheck is read before declined; make only declined throw.
      final failing = FlakyPrefs()
        ..last = prefs.last
        ..declinedVersion = '0.1.10';
      final c2 = UpdateController(
        client: client,
        prefs: _DeclinedThrows(failing),
        installer: installer,
        packageInfo: () async => PackageInfo(
          appName: 'littup',
          packageName: 'fyi.littup',
          version: '0.1.9',
          buildNumber: '10',
        ),
        autoCheckEnabled: true,
        now: () => clock,
        open: (_) async => true,
      );
      await c2.autoCheck();
      expect(c2.state, isA<Available>());
    });

    test('a failing write still returns to idle', () async {
      final c = await dueController();
      await c.autoCheck();
      prefs.failWrites = true;
      await c.decline();
      expect(c.state, isA<Idle>());
    });

    test('decline outside an offer is a no-op', () async {
      final c = make();
      await c.decline();
      expect(prefs.declinedVersion, isNull);
    });
  });

  group('manual check', () {
    test('ignores the 24 hour rule and the switch', () async {
      final c = make();
      prefs.last = clock;
      prefs.auto = false;
      await c.checkNow();
      expect(client.fetches, 1);
      expect(c.state, isA<Available>());
      expect((c.state as Available).automatic, isFalse);
    });

    test('says when up to date, and dismiss returns to idle', () async {
      final c = make();
      client.release = releaseOf('v0.1.9');
      await c.checkNow();
      expect(c.state, isA<UpToDate>());
      c.dismiss();
      expect(c.state, isA<Idle>());
    });

    test('reports a failure without an offer', () async {
      final c = make();
      client.onFetch = () => const UpdateException(UpdateError.offline);
      await c.checkNow();
      expect(c.state, isA<Failed>());
      expect((c.state as Failed).error, UpdateError.offline);
      expect((c.state as Failed).release, isNull);
      expect(prefs.last, isNull);
      c.dismiss();
      expect(c.state, isA<Idle>());
    });

    test('an unexpected error is reported as unknown', () async {
      final c = make();
      client.onFetch = () => throw StateError('boom');
      await c.checkNow();
      expect((c.state as Failed).error, UpdateError.unknown);
    });

    test('unreadable package info is reported', () async {
      final c = make();
      packageInfoError = MissingPluginException();
      await c.checkNow();
      expect((c.state as Failed).error, UpdateError.invalidResponse);
      expect(client.fetches, 0);
    });

    test('respects the rate limit without touching the network', () async {
      final c = make();
      final until = clock.add(const Duration(hours: 1));
      client.onFetch = () =>
          UpdateException(UpdateError.rateLimited, retryAt: until);
      await c.checkNow();
      expect((c.state as Failed).error, UpdateError.rateLimited);
      expect((c.state as Failed).retryAt, until);
      c.dismiss();
      await c.checkNow();
      expect(client.fetches, 1);
      expect((c.state as Failed).error, UpdateError.rateLimited);
      c.dismiss();
      clock = clock.add(const Duration(hours: 2));
      client.onFetch = null;
      await c.checkNow();
      expect(client.fetches, 2);
      expect(c.state, isA<Available>());
    });

    test('is a no-op while an offer is pending or busy', () async {
      final c = make();
      await c.checkNow();
      await c.checkNow();
      expect(client.fetches, 1);
      final d = make();
      await Future.wait([d.checkNow(), d.checkNow()]);
      expect(client.fetches, 2);
    });

    test('works for store installs', () async {
      installerStore = 'com.android.vending';
      final c = make();
      await c.checkNow();
      expect(c.state, isA<Available>());
      await c.accept();
      expect(opened.single.toString(),
          'https://play.google.com/store/apps/details?id=fyi.littup');
      expect(c.state, isA<Idle>());
      expect(installer.log, isEmpty);
    });
  });

  group('accepting', () {
    test('F-Droid installs open the F-Droid page', () async {
      installerStore = 'org.fdroid.fdroid';
      final c = make();
      await c.checkNow();
      await c.accept();
      expect(opened.single.toString(), 'https://f-droid.org/packages/fyi.littup');
    });

    test('an unknown installer opens the release page', () async {
      installerStore = 'dev.imranr.obtainium';
      final c = make();
      await c.checkNow();
      await c.accept();
      expect(opened.single.toString(),
          'https://github.com/richizo/littup/releases/tag/v0.1.10');
      expect(installer.log, isEmpty);
    });

    test('a release without apk opens the page even when sideloaded', () async {
      client.release = releaseOf('v0.1.10', apk: false);
      final c = make();
      await c.checkNow();
      await c.accept();
      expect(opened.single.path, '/richizo/littup/releases/tag/v0.1.10');
      expect(client.downloads, isEmpty);
    });

    test('a browser that will not open is reported', () async {
      installerStore = 'dev.imranr.obtainium';
      openResult = false;
      final c = make();
      await c.checkNow();
      await c.accept();
      expect(c.state, isA<Failed>());
      expect((c.state as Failed).release, isNotNull);
    });

    test('accept outside an offer is a no-op', () async {
      final c = make();
      await c.accept();
      expect(opened, isEmpty);
      expect(c.state, isA<Idle>());
    });
  });

  group('sideload flow', () {
    Future<UpdateController> offered() async {
      final c = make();
      await c.checkNow();
      return c;
    }

    test('downloads, verifies and installs in the foreground', () async {
      final c = await offered();
      final states = <Type>[];
      c.addListener(() => states.add(c.state.runtimeType));
      client.onDownload = (progress, cancel) async {
        progress(10);
        progress(15);
        progress(500);
      };
      unawaited(c.accept());
      await settle();
      expect(installer.log,
          ['prepare', 'verify 0.1.10', 'install 0.1.10']);
      expect(c.state, isA<Installing>());
      expect(states.where((s) => s == Downloading).length, 3);
      installer.installs.single.complete();
      await settle();
      expect(c.state, isA<Idle>());
    });

    test('progress only notifies when the percentage changes', () async {
      final c = await offered();
      var downloading = 0;
      c.addListener(() {
        if (c.state is Downloading) downloading++;
      });
      installer.completeInstalls = true;
      client.onDownload = (progress, cancel) async {
        for (var i = 1; i <= 1000; i++) {
          progress(i);
        }
      };
      await c.accept();
      expect(downloading, lessThanOrEqualTo(102));
    });

    test('without the install permission it waits and explains', () async {
      installer.allowed = false;
      final c = await offered();
      await c.accept();
      expect(c.state, isA<AwaitingPermission>());
      expect(client.downloads, isEmpty);

      await c.onResumed();
      expect(c.state, isA<AwaitingPermission>());

      await c.openInstallSettings();
      expect(installer.log, ['settings']);
      expect(prefs.last, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));

      installer.allowed = true;
      unawaited(c.onResumed());
      await settle();
      expect(client.downloads, hasLength(1));
      expect(c.state, isA<Installing>());
    });

    test('cancelling the permission explanation returns to the offer',
        () async {
      installer.allowed = false;
      final c = await offered();
      await c.accept();
      c.dismiss();
      expect(c.state, isA<Available>());
    });

    test('openInstallSettings outside the wait is a no-op', () async {
      final c = await offered();
      await c.openInstallSettings();
      expect(installer.log, isEmpty);
    });

    test('a settings screen that will not open is reported', () async {
      installer.allowed = false;
      final c = await offered();
      await c.accept();
      final failing = _FailingSettings(installer);
      final c2 = UpdateController(
        client: client,
        prefs: prefs,
        installer: failing,
        packageInfo: () async => PackageInfo(
          appName: 'littup',
          packageName: 'fyi.littup',
          version: '0.1.9',
          buildNumber: '10',
        ),
        autoCheckEnabled: false,
        open: (_) async => true,
      );
      await c2.checkNow();
      await c2.accept();
      await c2.openInstallSettings();
      expect(c2.state, isA<Failed>());
    });

    test('a permission query that throws is a failure', () async {
      final c = await offered();
      installer.canInstallError = PlatformException(code: 'x');
      await c.accept();
      expect(c.state, isA<Failed>());
    });

    test('finishing in the background waits for the app to return', () async {
      final c = await offered();
      c.onPaused();
      await c.accept();
      expect(c.state, isA<ReadyToInstall>());
      expect(installer.log, ['prepare', 'verify 0.1.10']);
      unawaited(c.onResumed());
      await settle();
      expect(c.state, isA<Installing>());
      expect(installer.log.last, 'install 0.1.10');
    });

    test('cancelling the download returns to the offer', () async {
      final c = await offered();
      client.onDownload = (progress, cancel) async {
        while (!cancel!.isCancelled) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        throw const UpdateException(UpdateError.aborted);
      };
      final done = c.accept();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(c.state, isA<Downloading>());
      c.cancelDownload();
      await done;
      expect(c.state, isA<Available>());
      expect(installer.log, contains('clear'));
    });

    test('cancelDownload outside a download does nothing', () async {
      final c = await offered();
      c.cancelDownload();
      expect(c.state, isA<Available>());
    });

    test('a download failure can be retried', () async {
      final c = await offered();
      client.onDownload = (p, cancel) async =>
          throw const UpdateException(UpdateError.integrity);
      await c.accept();
      expect((c.state as Failed).error, UpdateError.integrity);
      expect(installer.log, contains('clear'));
      client.onDownload = null;
      unawaited(c.accept());
      await settle();
      expect(c.state, isA<Installing>());
      expect(client.downloads, hasLength(2));
    });

    test('an unexpected download error is unknown', () async {
      final c = await offered();
      client.onDownload = (p, cancel) async => throw StateError('x');
      await c.accept();
      expect((c.state as Failed).error, UpdateError.unknown);
    });

    test('a wrong signature fails closed and deletes the file', () async {
      final c = await offered();
      installer.verifyError = const ApkInstallException('wrong_signature');
      await c.accept();
      expect((c.state as Failed).error, UpdateError.untrusted);
      expect(installer.log, contains('clear'));
      expect(installer.log.where((l) => l.startsWith('install')), isEmpty);
    });

    test('the system prompt cancelled returns to the offer', () async {
      final c = await offered();
      installer.installError = const ApkInstallException('aborted');
      await c.accept();
      expect(c.state, isA<Available>());
    });

    test('a blocked install is a failure', () async {
      final c = await offered();
      installer.installError = const ApkInstallException('blocked');
      await c.accept();
      expect((c.state as Failed).error, UpdateError.blocked);
    });

    test('an unexpected install error is unknown', () async {
      final c = await offered();
      installer.installError = StateError('x');
      await c.accept();
      expect((c.state as Failed).error, UpdateError.unknown);
    });

    test('trying again abandons the previous prompt', () async {
      final c = await offered();
      unawaited(c.accept());
      await settle();
      expect(c.state, isA<Installing>());
      unawaited(c.accept());
      await settle();
      expect(installer.installs, hasLength(2));
      // The abandoned session reports back late; it must not disturb the new one.
      installer.installs.first.completeError(const ApkInstallException('aborted'));
      await settle();
      expect(c.state, isA<Installing>());
      installer.installs.last.complete();
      await settle();
      expect(c.state, isA<Idle>());
    });

    test('closing the prompt keeps the offer and the file', () async {
      final c = await offered();
      unawaited(c.accept());
      await settle();
      installer.log.clear();
      c.dismiss();
      expect(c.state, isA<Available>());
      expect(installer.log, isEmpty);
      installer.installs.single.completeError(const ApkInstallException('aborted'));
      await settle();
      expect(c.state, isA<Available>());
    });

    test('closing a failure returns to the offer and removes the file',
        () async {
      final c = await offered();
      installer.verifyError = const ApkInstallException('wrong_signature');
      await c.accept();
      installer.log.clear();
      c.dismiss();
      expect(c.state, isA<Available>());
      await Future<void>.delayed(Duration.zero);
      expect(installer.log, ['clear']);
    });

    test('dismiss during other states changes nothing', () async {
      final c = make();
      c.dismiss();
      expect(c.state, isA<Idle>());
    });

    test('disposing mid-download cancels it quietly', () async {
      final c = await offered();
      client.onDownload = (progress, cancel) async {
        while (!cancel!.isCancelled) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        throw const UpdateException(UpdateError.aborted);
      };
      final done = c.accept();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      c.dispose();
      await done;
    });
  });

  group('reentrancy and bookkeeping', () {
    Future<UpdateController> offered() async {
      final c = make();
      await c.checkNow();
      return c;
    }

    test('accepting twice while the permission is queried downloads once',
        () async {
      final c = await offered();
      installer.canInstallGate = Completer<bool>();
      installer.completeInstalls = true;
      final first = c.accept();
      final second = c.accept();
      installer.canInstallGate!.complete(true);
      await Future.wait([first, second]);
      expect(client.downloads, hasLength(1));
    });

    test('declining while the permission is queried starts nothing', () async {
      final c = await offered();
      installer.canInstallGate = Completer<bool>();
      final accepting = c.accept();
      await c.decline();
      installer.canInstallGate!.complete(true);
      await accepting;
      expect(client.downloads, isEmpty);
      expect(c.state, isA<Idle>());
    });

    test('two resumes in the permission wait download once', () async {
      installer.allowed = false;
      final c = await offered();
      await c.accept();
      installer.allowed = true;
      installer.completeInstalls = true;
      await Future.wait([c.onResumed(), c.onResumed()]);
      expect(client.downloads, hasLength(1));
    });

    test('giving up the permission restores the check stamp', () async {
      installer.allowed = false;
      final c = await offered();
      await c.accept();
      await c.openInstallSettings();
      expect(prefs.last, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      c.dismiss();
      await settle();
      expect(prefs.last, clock);
    });

    test('a failing stamp write is covered by memory', () async {
      final c = make();
      prefs.failWrites = true;
      await c.autoCheck();
      clock = clock.add(const Duration(hours: 25));
      await c.autoCheck();
      expect(client.fetches, 1);
    });

    test('the last completed check is recorded only on success', () async {
      final c = make();
      client.onFetch = () => const UpdateException(UpdateError.invalidResponse);
      await c.checkNow();
      expect(prefs.success, isNull);
      expect(c.lastSuccess, isNull);
      c.dismiss();
      client.onFetch = null;
      await c.checkNow();
      expect(prefs.success, clock);
      expect(c.lastSuccess, clock);
    });

    test('the native failure code is kept apart from the coarse error',
        () async {
      final c = await offered();
      installer.verifyError = const ApkInstallException('not_newer');
      await c.accept();
      final failed = c.state as Failed;
      expect(failed.error, UpdateError.untrusted);
      expect(failed.code, 'not_newer');
    });

    test('a browser that will not open reports the address', () async {
      installerStore = 'dev.imranr.obtainium';
      openResult = false;
      final c = await offered();
      await c.accept();
      final failed = c.state as Failed;
      expect(failed.error, UpdateError.cannotOpen);
      expect(failed.openTarget.toString(),
          'https://github.com/richizo/littup/releases/tag/v0.1.10');
    });

    test('closing the wait for the app to return drops the install', () async {
      final c = await offered();
      c.onPaused();
      await c.accept();
      expect(c.state, isA<ReadyToInstall>());
      c.dismiss();
      expect(c.state, isA<Available>());
      await c.onResumed();
      expect(installer.log.where((l) => l.startsWith('install')), isEmpty);
    });

    test('the prompt notification marks the install as confirmed', () async {
      final c = await offered();
      unawaited(c.accept());
      await settle();
      expect((c.state as Installing).promptShown, isFalse);
      installer.firePrompt();
      expect((c.state as Installing).promptShown, isTrue);
      expect(installer.lastInstallHash, 'a' * 64);
    });

    test('offer covers every state that carries a release', () async {
      final c = await offered();
      expect(c.offer, isNotNull);
      await c.decline();
      expect(c.offer, isNull);
    });
  });

  group('housekeeping', () {
    test('clears a leftover file at start for sideloads only', () async {
      await make().clearStale();
      expect(installer.log, ['clear']);
      installer.log.clear();
      installerStore = 'com.android.vending';
      await make().clearStale();
      expect(installer.log, isEmpty);
    });

    test('survives a missing plugin', () async {
      packageInfoError = MissingPluginException();
      await make().clearStale();
      expect(installer.log, isEmpty);
    });

    test('survives a failing clear', () async {
      final c = UpdateController(
        client: client,
        prefs: prefs,
        installer: _ThrowingClear(),
        packageInfo: () async => PackageInfo(
          appName: 'littup',
          packageName: 'fyi.littup',
          version: '0.1.9',
          buildNumber: '10',
        ),
        autoCheckEnabled: false,
        open: (_) async => true,
      );
      await c.clearStale();
    });

    test('the switch is read and written through the prefs', () async {
      final c = make();
      expect(await c.readAutoEnabled(), isTrue);
      await c.writeAutoEnabled(false);
      expect(prefs.auto, isFalse);
      prefs.failReads = true;
      expect(await c.readAutoEnabled(), isFalse);
      prefs.failWrites = true;
      expect(await c.writeAutoEnabled(true), isFalse);
      prefs.failWrites = false;
      expect(await c.writeAutoEnabled(true), isTrue);
    });

    test('exposes the installed version and origin after init', () async {
      final c = make();
      expect(c.installedVersion, isNull);
      expect(await c.init(), isTrue);
      expect('${c.installedVersion}', '0.1.9');
      expect(c.origin, isNotNull);
      expect(await c.init(), isTrue);
    });
  });
}

class _DeclinedThrows extends InMemoryUpdatePrefs {
  final FlakyPrefs inner;
  _DeclinedThrows(this.inner) {
    last = inner.last;
  }

  @override
  Future<String?> declined() async => throw StateError('read');
}

class _FailingSettings extends FakeInstaller {
  _FailingSettings(FakeInstaller base) {
    allowed = false;
  }

  @override
  Future<void> openInstallSettings() async => throw StateError('no settings');
}

class _ThrowingClear extends FakeInstaller {
  @override
  Future<void> clear() async => throw StateError('x');
}
