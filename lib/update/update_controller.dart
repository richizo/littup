import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/update/apk_installer.dart';
import 'package:littup/update/app_version.dart';
import 'package:littup/update/install_origin.dart';
import 'package:littup/update/release_client.dart';
import 'package:littup/update/release_info.dart';
import 'package:littup/update/update_error.dart';
import 'package:littup/update/update_prefs.dart';

sealed class UpdateState {
  const UpdateState();
}

class Idle extends UpdateState {
  const Idle();
}

class Checking extends UpdateState {
  const Checking();
}

class UpToDate extends UpdateState {
  const UpToDate();
}

class Available extends UpdateState {
  final ReleaseInfo release;

  /// Found by the daily check, not by the user: only these open the dialog on
  /// their own.
  final bool automatic;
  const Available(this.release, {this.automatic = false});
}

class AwaitingPermission extends UpdateState {
  final ReleaseInfo release;
  const AwaitingPermission(this.release);
}

class Downloading extends UpdateState {
  final ReleaseInfo release;
  final int received;
  final int total;
  const Downloading(this.release, this.received, this.total);
}

class Verifying extends UpdateState {
  final ReleaseInfo release;
  const Verifying(this.release);
}

class ReadyToInstall extends UpdateState {
  final ReleaseInfo release;
  const ReadyToInstall(this.release);
}

class Installing extends UpdateState {
  final ReleaseInfo release;

  /// False while the APK is still being copied into the install session.
  final bool promptShown;
  const Installing(this.release, {this.promptShown = false});
}

class Failed extends UpdateState {
  final UpdateError error;

  /// Present when the failure happened after an offer: it can be retried.
  final ReleaseInfo? release;
  final DateTime? retryAt;

  /// Native failure code (`wrong_signature`, `not_newer`...), kept apart from
  /// the coarse [error] so a support report can tell them apart.
  final String? code;

  /// For [UpdateError.cannotOpen]: the address that could not be opened.
  final Uri? openTarget;
  const Failed(
    this.error, {
    this.release,
    this.retryAt,
    this.code,
    this.openTarget,
  });
}

const _checkInterval = Duration(hours: 24);
const _networkBackoff = Duration(hours: 1);

class UpdateController extends ChangeNotifier {
  final ReleaseClient _client;
  final UpdatePrefs _prefs;
  final ApkInstaller _installer;
  final Future<PackageInfo> Function() _packageInfo;
  final bool autoCheckEnabled;
  final DateTime Function() _now;
  final Future<bool> Function(Uri) _open;

  UpdateController({
    required ReleaseClient client,
    required UpdatePrefs prefs,
    required ApkInstaller installer,
    required Future<PackageInfo> Function() packageInfo,
    required this.autoCheckEnabled,
    DateTime Function()? now,
    required Future<bool> Function(Uri) open,
  }) : _client = client,
       _prefs = prefs,
       _installer = installer,
       _packageInfo = packageInfo,
       _now = now ?? DateTime.now,
       _open = open {
    _installer.onPromptShown = _onPrompt;
  }

  UpdateState _state = const Idle();
  UpdateState get state => _state;

  ReleaseInfo? get offer => switch (_state) {
    Available(:final release) => release,
    AwaitingPermission(:final release) => release,
    Downloading(:final release) => release,
    Verifying(:final release) => release,
    ReadyToInstall(:final release) => release,
    Installing(:final release) => release,
    Failed(:final release) => release,
    _ => null,
  };

  void _log(String stage, {String? code, ReleaseInfo? release}) {
    final v = release == null ? '' : ' v=${release.version}';
    debugPrint('[update] $stage${code == null ? '' : ' code=$code'}$v '
        'at=${_now().toUtc().toIso8601String()}');
  }

  AppVersion? _installed;
  String? _installerStore;
  InstallOrigin? _origin;
  AppVersion? get installedVersion => _installed;
  InstallOrigin? get origin => _origin;

  bool _busy = false;
  bool _beginning = false;
  // Kept in memory too: when the write fails, a restart of the check loop in
  // this session must still see the stamp.
  DateTime? _memLast;
  DateTime? _savedStamp;
  bool _stampZeroed = false;
  DateTime? _lastSuccess;
  DateTime? get lastSuccess => _lastSuccess;
  bool _foreground = true;
  bool _disposed = false;
  DateTime? _backoffUntil;
  DateTime? _rateLimitedUntil;
  CancelToken? _cancel;
  // A retry abandons the previous install session, whose pending call then
  // completes as aborted; the generation keeps that late result from touching
  // the new attempt.
  int _installRun = 0;

  void _set(UpdateState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _installer.onPromptShown = null;
    _cancel?.cancel();
    super.dispose();
  }

  /// Reads the installed version and installer. False when unreadable.
  Future<bool> init() async {
    if (_origin != null) return true;
    try {
      final info = await _packageInfo();
      final version = AppVersion.parseInstalled(info.version);
      if (version == null) return false;
      _installed = version;
      _installerStore = info.installerStore;
      _origin = classifyInstaller(_installerStore);
      try {
        _lastSuccess = await _prefs.lastSuccess();
      } catch (_) {}
      if (!_disposed) notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Uri get _storeUri => storeUriFor(_installerStore);

  /// Removes a leftover APK (a successful install kills the process before
  /// anything can clean up).
  Future<void> clearStale() async {
    if (!await init() || _origin != InstallOrigin.sideload) return;
    try {
      await _installer.clear();
    } catch (_) {}
  }

  /// False when unreadable: [autoCheck] does not check in that case either,
  /// so the switch must not claim to be on.
  Future<bool> readAutoEnabled() async {
    try {
      return await _prefs.autoEnabled();
    } catch (_) {
      return false;
    }
  }

  /// False when the choice could not be saved.
  Future<bool> writeAutoEnabled(bool value) async {
    try {
      await _prefs.setAutoEnabled(value);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> autoCheck() async {
    if (!autoCheckEnabled || _busy || _state is! Idle) return;
    _busy = true;
    try {
      if (!await init() || _origin == InstallOrigin.store) return;
      DateTime? last;
      try {
        if (!await _prefs.autoEnabled()) return;
        last = await _prefs.lastCheck();
      } catch (_) {
        return;
      }
      final now = _now();
      final mem = _memLast;
      if (last == null || (mem != null && mem.isAfter(last))) last = mem;
      if (last == null) {
        await _markChecked();
        return;
      }
      final due = now.isBefore(last) || now.difference(last) >= _checkInterval;
      if (!due) return;
      if (_isBefore(now, _backoffUntil) || _isBefore(now, _rateLimitedUntil)) {
        return;
      }
      await _check(manual: false);
    } finally {
      _busy = false;
    }
  }

  bool _isBefore(DateTime now, DateTime? limit) =>
      limit != null && now.isBefore(limit);

  Future<void> checkNow() async {
    final s = _state;
    final free =
        s is Idle || s is UpToDate || (s is Failed && s.release == null);
    if (_busy || !free) return;
    _busy = true;
    try {
      if (!await init()) {
        _set(const Failed(UpdateError.invalidResponse));
        return;
      }
      final until = _rateLimitedUntil;
      if (until != null && _now().isBefore(until)) {
        _set(Failed(UpdateError.rateLimited, retryAt: until));
        return;
      }
      await _check(manual: true);
    } finally {
      _busy = false;
    }
  }

  Future<void> _check({required bool manual}) async {
    _set(const Checking());
    try {
      final release = await _client.fetchLatest(
        onResponse: () => unawaited(_markChecked()),
      );
      await _markChecked();
      await _markSuccess();
      _log('check ok', release: release);
      if (!(release.version > _installed!)) {
        _set(manual ? const UpToDate() : const Idle());
        return;
      }
      if (!manual && await _declinedVersion() == release.version.toString()) {
        _set(const Idle());
        return;
      }
      _set(Available(release, automatic: !manual));
    } on UpdateException catch (e) {
      if (e.gotResponse) await _markChecked();
      _log('check failed', code: e.error.name);
      if (e.error == UpdateError.rateLimited) _rateLimitedUntil = e.retryAt;
      if (e.error == UpdateError.offline) {
        _backoffUntil = _now().add(_networkBackoff);
      }
      _set(manual ? Failed(e.error, retryAt: e.retryAt) : const Idle());
    } catch (_) {
      _log('check failed', code: 'unexpected');
      _set(manual ? const Failed(UpdateError.unknown) : const Idle());
    }
  }

  Future<String?> _declinedVersion() async {
    try {
      return await _prefs.declined();
    } catch (_) {
      return null;
    }
  }

  Future<void> _markChecked([DateTime? at]) async {
    final when = at ?? _now();
    _memLast = when;
    try {
      await _prefs.setLastCheck(when);
    } catch (_) {}
  }

  Future<void> _markSuccess() async {
    final when = _now();
    _lastSuccess = when;
    try {
      await _prefs.setLastSuccess(when);
    } catch (_) {}
  }

  Future<void> decline() async {
    final s = _state;
    if (s is! Available) return;
    try {
      await _prefs.setDeclined(s.release.version.toString());
    } catch (_) {}
    _set(const Idle());
  }

  /// Sim: from an offer or a failed attempt, starts the update; from the
  /// install prompt, asks Android again.
  Future<void> accept() async {
    final s = _state;
    if (s is Installing) {
      await _runInstall(s.release);
      return;
    }
    final ReleaseInfo? offered = switch (s) {
      Available(:final release) => release,
      Failed(:final release) => release,
      _ => null,
    };
    if (offered == null) return;
    final release = offered;
    if (_origin == InstallOrigin.store) {
      await _openOrFail(_storeUri, release);
    } else if (_origin != InstallOrigin.sideload || release.apk == null) {
      await _openOrFail(release.pageUri, release);
    } else {
      await _begin(release, s);
    }
  }

  Future<void> _openOrFail(Uri uri, ReleaseInfo release) async {
    var opened = false;
    try {
      opened = await _open(uri);
    } catch (_) {}
    _set(
      opened
          ? const Idle()
          : Failed(UpdateError.cannotOpen, release: release, openTarget: uri),
    );
  }

  /// [from] is the state that asked: if it changed while the permission was
  /// being queried (declined, closed, accepted twice), nothing else happens.
  Future<void> _begin(ReleaseInfo release, UpdateState from) async {
    if (_beginning) return;
    _beginning = true;
    bool allowed;
    try {
      allowed = await _installer.canInstall();
    } catch (_) {
      allowed = false;
      if (identical(_state, from)) {
        _log('permission query failed', release: release);
        _set(Failed(UpdateError.unknown, release: release));
      }
      return;
    } finally {
      _beginning = false;
    }
    if (!identical(_state, from)) return;
    if (!allowed) {
      _set(AwaitingPermission(release));
      return;
    }
    await _download(release);
  }

  Future<void> openInstallSettings() async {
    if (_state is! AwaitingPermission) return;
    // Granting the permission kills the process on some Android versions;
    // zeroing the stamp makes the reborn app check and offer again at once.
    // If the user gives up instead, the stamp is put back.
    if (!_stampZeroed) {
      try {
        _savedStamp = _memLast ?? await _prefs.lastCheck();
      } catch (_) {
        _savedStamp = null;
      }
      _stampZeroed = true;
    }
    await _markChecked(DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
    try {
      await _installer.openInstallSettings();
    } catch (_) {
      final s = _state;
      if (s is AwaitingPermission) {
        _set(Failed(UpdateError.unknown, release: s.release));
      }
    }
  }

  Future<void> _restoreStamp() async {
    if (!_stampZeroed) return;
    _stampZeroed = false;
    await _markChecked(_savedStamp ?? _now());
    _savedStamp = null;
  }

  Future<void> _download(ReleaseInfo release) async {
    final apk = release.apk!;
    final cancel = _cancel = CancelToken();
    unawaited(_restoreStamp());
    _log('download start', release: release);
    _set(Downloading(release, 0, apk.size));
    var lastPercent = 0;
    try {
      final target = await _installer.prepareTarget();
      await _client.download(
        release,
        target,
        cancel: cancel,
        onProgress: (received) {
          final percent = received * 100 ~/ apk.size;
          if (percent == lastPercent || _state is! Downloading) return;
          lastPercent = percent;
          _set(Downloading(release, received, apk.size));
        },
      );
      _set(Verifying(release));
      await _installer.verify(release.version.toString());
    } on UpdateException catch (e) {
      await _afterFailure(release, e.error, stage: 'download');
      return;
    } on ApkInstallException catch (e) {
      await _afterFailure(release, e.error, code: e.code, stage: 'verify');
      return;
    } catch (_) {
      await _afterFailure(release, UpdateError.unknown, stage: 'download');
      return;
    } finally {
      if (_cancel == cancel) _cancel = null;
    }
    if (_disposed) return;
    if (_foreground) {
      await _runInstall(release);
    } else {
      _set(ReadyToInstall(release));
    }
  }

  Future<void> _afterFailure(
    ReleaseInfo release,
    UpdateError error, {
    String? code,
    required String stage,
  }) async {
    _log('$stage failed', code: code ?? error.name, release: release);
    try {
      await _installer.clear();
    } catch (_) {}
    _set(
      error == UpdateError.aborted
          ? Available(release)
          : Failed(error, release: release, code: code),
    );
  }

  Future<void> _runInstall(ReleaseInfo release) async {
    final run = ++_installRun;
    final apk = release.apk!;
    _set(Installing(release));
    try {
      await _installer.install(
        release.version.toString(),
        sha256: apk.sha256,
        size: apk.size,
      );
      _log('install ok', release: release);
      if (run == _installRun) _set(const Idle());
    } on ApkInstallException catch (e) {
      if (run == _installRun) {
        await _afterFailure(release, e.error, code: e.code, stage: 'install');
      }
    } catch (_) {
      if (run == _installRun) {
        await _afterFailure(release, UpdateError.unknown, stage: 'install');
      }
    }
  }

  void _onPrompt() {
    final s = _state;
    if (s is Installing) _set(Installing(s.release, promptShown: true));
  }

  void cancelDownload() {
    if (_state is Downloading) _cancel?.cancel();
  }

  /// Closes a failure, the install prompt or the permission explanation,
  /// returning to the offer when there is one.
  void dismiss() {
    final s = _state;
    switch (s) {
      case AwaitingPermission() ||
          Installing() ||
          ReadyToInstall() ||
          Failed():
        final release = offer;
        _installRun++;
        unawaited(_restoreStamp());
        if (release == null) {
          _set(const Idle());
          return;
        }
        // The Android prompt may still be open and needs its session; the
        // file is removed at the final status or on the next start.
        if (s is! Installing) unawaited(_clearQuietly());
        _set(Available(release));
      case UpToDate():
        _set(const Idle());
      default:
        break;
    }
  }

  Future<void> _clearQuietly() async {
    try {
      await _installer.clear();
    } catch (_) {}
  }

  void onPaused() => _foreground = false;

  Future<void> onResumed() async {
    _foreground = true;
    final s = _state;
    if (s is AwaitingPermission) {
      try {
        final allowed = await _installer.canInstall();
        if (allowed && identical(_state, s)) await _download(s.release);
      } catch (_) {}
    } else if (s is ReadyToInstall) {
      await _runInstall(s.release);
    } else {
      await autoCheck();
    }
  }
}
