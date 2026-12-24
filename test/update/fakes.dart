import 'dart:async';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/update/apk_installer.dart';
import 'package:littup/update/release_client.dart';
import 'package:littup/update/release_info.dart';
import 'package:littup/update/update_controller.dart';
import 'package:littup/update/update_error.dart';
import 'package:littup/update/update_prefs.dart';

ReleaseInfo releaseOf(String tag, {bool apk = true, String body = 'notes'}) =>
    ReleaseInfo.parse({
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'published_at': '2026-12-24T01:27:17Z',
  'body': body,
  'assets': [
    if (apk)
      {
        'name': 'app-release.apk',
        'state': 'uploaded',
        'size': 1000,
        'digest': 'sha256:${'a' * 64}',
      },
  ],
});

class FakeClient implements ReleaseClient {
  int fetches = 0;
  Completer<void>? fetchGate;
  Object? Function()? onFetch;
  ReleaseInfo release = releaseOf('v0.1.10');
  final downloads = <ReleaseInfo>[];
  Future<void> Function(void Function(int) onProgress, CancelToken? cancel)?
  onDownload;

  @override
  Future<ReleaseInfo> fetchLatest({void Function()? onResponse}) async {
    fetches++;
    await fetchGate?.future;
    final r = onFetch?.call();
    if (r is! UpdateException || r.gotResponse) onResponse?.call();
    if (r is UpdateException) throw r;
    return release;
  }

  @override
  Future<void> download(
    ReleaseInfo release,
    File target, {
    void Function(int received)? onProgress,
    CancelToken? cancel,
  }) async {
    downloads.add(release);
    await onDownload?.call(onProgress ?? (_) {}, cancel);
  }
}

class FakeInstaller implements ApkInstaller {
  bool allowed = true;
  final log = <String>[];
  Object? verifyError;
  Object? canInstallError;
  Completer<void>? installGate;
  final installs = <Completer<void>>[];
  Object? installError;
  String? lastInstallHash;
  void Function()? _prompt;
  Completer<bool>? canInstallGate;

  @override
  set onPromptShown(void Function()? callback) => _prompt = callback;

  void firePrompt() => _prompt?.call();
  bool completeInstalls = false;

  @override
  Future<bool> canInstall() async {
    if (canInstallError != null) throw canInstallError!;
    if (canInstallGate != null) return canInstallGate!.future;
    return allowed;
  }

  @override
  Future<void> openInstallSettings() async => log.add('settings');

  @override
  Future<File> prepareTarget() async {
    log.add('prepare');
    return File('/nowhere/update.apk');
  }

  @override
  Future<void> verify(String versionName) async {
    log.add('verify $versionName');
    if (verifyError != null) throw verifyError!;
  }

  @override
  Future<void> install(
    String versionName, {
    required String sha256,
    required int size,
  }) {
    log.add('install $versionName');
    lastInstallHash = sha256;
    final c = Completer<void>();
    installs.add(c);
    if (installError != null) return Future.error(installError!);
    if (completeInstalls) c.complete();
    return c.future;
  }

  @override
  Future<void> clear() async => log.add('clear');
}

class FlakyPrefs extends InMemoryUpdatePrefs {
  bool failReads = false;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<bool> autoEnabled() async {
    if (failReads) throw StateError('read');
    return super.autoEnabled();
  }

  @override
  Future<DateTime?> lastCheck() async {
    if (failReads) throw StateError('read');
    return super.lastCheck();
  }

  @override
  Future<String?> declined() async {
    if (failReads) throw StateError('read');
    return super.declined();
  }

  @override
  Future<void> setLastCheck(DateTime value) async {
    if (failWrites) throw StateError('write');
    writes++;
    return super.setLastCheck(value);
  }

  @override
  Future<void> setDeclined(String version) async {
    if (failWrites) throw StateError('write');
    return super.setDeclined(version);
  }

  @override
  Future<void> setAutoEnabled(bool value) async {
    if (failWrites) throw StateError('write');
    return super.setAutoEnabled(value);
  }
}

// `install` only returns on a final status, so flows that reach it never
// finish on their own: tests start them and let the microtasks drain.
Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

UpdateController testController({
  FakeClient? client,
  FakeInstaller? installer,
  InMemoryUpdatePrefs? prefs,
  String? installerStore,
  List<Uri>? opened,
  bool auto = false,
  DateTime Function()? now,
}) => UpdateController(
  client: client ?? FakeClient(),
  prefs: prefs ?? InMemoryUpdatePrefs(),
  installer: installer ?? FakeInstaller(),
  packageInfo: () async => PackageInfo(
    appName: 'littup',
    packageName: 'fyi.littup',
    version: '0.1.9',
    buildNumber: '10',
    installerStore: installerStore,
  ),
  autoCheckEnabled: auto,
  now: now,
  open: (uri) async {
    opened?.add(uri);
    return true;
  },
);
