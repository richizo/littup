import 'dart:io';

import 'package:flutter/services.dart';

import 'package:littup/update/update_error.dart';

/// Failure reported by the native installer; [code] is the channel error code.
class ApkInstallException implements Exception {
  final String code;
  const ApkInstallException(this.code);

  UpdateError get error => switch (code) {
    'aborted' => UpdateError.aborted,
    'blocked' => UpdateError.blocked,
    'incompatible' => UpdateError.incompatible,
    'integrity' => UpdateError.integrity,
    'storage' => UpdateError.storage,
    'unreadable' ||
    'wrong_package' ||
    'wrong_version' ||
    'not_newer' ||
    'wrong_signature' ||
    'conflict' ||
    'invalid' => UpdateError.untrusted,
    _ => UpdateError.unknown,
  };

  @override
  String toString() => 'ApkInstallException($code)';
}

abstract class ApkInstaller {
  /// Called when Android shows its confirmation prompt; until then the APK is
  /// still being copied into the install session.
  set onPromptShown(void Function()? callback);

  Future<bool> canInstall();
  Future<void> openInstallSettings();

  /// Deletes any previous APK and returns the fixed `updates/update.apk` in
  /// the app's private cache. Install methods take no path on purpose.
  Future<File> prepareTarget();
  Future<void> verify(String versionName);

  /// Completes only on a final status; the system prompt is not one. The
  /// native side hashes the APK while copying it and refuses a mismatch.
  Future<void> install(
    String versionName, {
    required String sha256,
    required int size,
  });
  Future<void> clear();
}

class MethodChannelApkInstaller implements ApkInstaller {
  final MethodChannel _channel;

  void Function()? _onPromptShown;

  MethodChannelApkInstaller([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('fyi.littup/update') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'promptShown') _onPromptShown?.call();
    });
  }

  @override
  set onPromptShown(void Function()? callback) => _onPromptShown = callback;

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw ApkInstallException(e.code);
    }
  }

  @override
  Future<bool> canInstall() async => await _call<bool>('canInstall') ?? false;

  @override
  Future<void> openInstallSettings() => _call<void>('openInstallSettings');

  @override
  Future<File> prepareTarget() async {
    final path = await _call<String>('prepareTarget');
    if (path == null) throw const ApkInstallException('failed');
    return File(path);
  }

  @override
  Future<void> verify(String versionName) =>
      _call<void>('verify', {'versionName': versionName});

  @override
  Future<void> install(
    String versionName, {
    required String sha256,
    required int size,
  }) => _call<void>('install', {
    'versionName': versionName,
    'sha256': sha256,
    'size': size,
  });

  @override
  Future<void> clear() => _call<void>('clear');
}
