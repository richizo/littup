import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/update/update_prefs.dart';

void main() {
  test('defaults: on, never checked, nothing declined', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const prefs = SecureUpdatePrefs();
    expect(await prefs.autoEnabled(), isTrue);
    expect(await prefs.lastCheck(), isNull);
    expect(await prefs.declined(), isNull);
  });

  test('round trips every value', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const prefs = SecureUpdatePrefs();
    await prefs.setAutoEnabled(false);
    expect(await prefs.autoEnabled(), isFalse);
    await prefs.setAutoEnabled(true);
    expect(await prefs.autoEnabled(), isTrue);
    final at = DateTime.utc(2026, 12, 24, 10, 30);
    await prefs.setLastCheck(at);
    expect(await prefs.lastCheck(), at);
    await prefs.setDeclined('0.1.10');
    expect(await prefs.declined(), '0.1.10');
  });

  test('uses its own keys', () async {
    FlutterSecureStorage.setMockInitialValues({'update.auto': '0'});
    expect(await const SecureUpdatePrefs().autoEnabled(), isFalse);
  });

  test('a corrupt timestamp reads as never checked', () async {
    FlutterSecureStorage.setMockInitialValues({'update.last_check': 'abc'});
    expect(await const SecureUpdatePrefs().lastCheck(), isNull);
  });

  test('in-memory prefs behave the same', () async {
    final prefs = InMemoryUpdatePrefs();
    expect(await prefs.autoEnabled(), isTrue);
    await prefs.setAutoEnabled(false);
    await prefs.setLastCheck(DateTime.utc(2026));
    await prefs.setDeclined('1.0.0');
    expect(await prefs.autoEnabled(), isFalse);
    expect(await prefs.lastCheck(), DateTime.utc(2026));
    expect(await prefs.declined(), '1.0.0');
  });
}
