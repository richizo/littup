import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class UpdatePrefs {
  /// Absent means on. Throws when storage is unreadable: callers must then not
  /// check, since the user's choice is unknown.
  Future<bool> autoEnabled();
  Future<void> setAutoEnabled(bool value);
  Future<DateTime?> lastCheck();
  Future<void> setLastCheck(DateTime value);
  Future<String?> declined();
  Future<void> setDeclined(String version);

  /// Last check that fetched and parsed a release, shown in the settings.
  /// Separate from [lastCheck], which throttles and also counts answers that
  /// were errors.
  Future<DateTime?> lastSuccess();
  Future<void> setLastSuccess(DateTime value);
}

// Own keys: SecureHostKeyStore prefixes everything with `known_host:`.
class SecureUpdatePrefs implements UpdatePrefs {
  static const autoKey = 'update.auto';
  static const lastCheckKey = 'update.last_check';
  static const declinedKey = 'update.declined';
  static const lastSuccessKey = 'update.last_success';

  final FlutterSecureStorage _storage;
  const SecureUpdatePrefs([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<bool> autoEnabled() async =>
      await _storage.read(key: autoKey) != '0';

  @override
  Future<void> setAutoEnabled(bool value) =>
      _storage.write(key: autoKey, value: value ? '1' : '0');

  Future<DateTime?> _readTime(String key) async {
    final raw = await _storage.read(key: key);
    final ms = raw == null ? null : int.tryParse(raw);
    return ms == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  Future<void> _writeTime(String key, DateTime value) =>
      _storage.write(key: key, value: '${value.toUtc().millisecondsSinceEpoch}');

  @override
  Future<DateTime?> lastCheck() => _readTime(lastCheckKey);

  @override
  Future<void> setLastCheck(DateTime value) => _writeTime(lastCheckKey, value);

  @override
  Future<DateTime?> lastSuccess() => _readTime(lastSuccessKey);

  @override
  Future<void> setLastSuccess(DateTime value) =>
      _writeTime(lastSuccessKey, value);

  @override
  Future<String?> declined() => _storage.read(key: declinedKey);

  @override
  Future<void> setDeclined(String version) =>
      _storage.write(key: declinedKey, value: version);
}

class InMemoryUpdatePrefs implements UpdatePrefs {
  bool auto = true;
  DateTime? last;
  String? declinedVersion;
  DateTime? success;

  @override
  Future<bool> autoEnabled() async => auto;
  @override
  Future<void> setAutoEnabled(bool value) async => auto = value;
  @override
  Future<DateTime?> lastCheck() async => last;
  @override
  Future<void> setLastCheck(DateTime value) async => last = value;
  @override
  Future<String?> declined() async => declinedVersion;
  @override
  Future<void> setDeclined(String version) async => declinedVersion = version;
  @override
  Future<DateTime?> lastSuccess() async => success;
  @override
  Future<void> setLastSuccess(DateTime value) async => success = value;
}
