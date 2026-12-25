import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/l10n/locale_preference.dart';

void main() {
  setUp(() {
    localeNotifier.value = null;
    resetLocalePreferenceForTest();
  });

  test('follows the system until a language is chosen', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await loadPersistedLocale();
    expect(localeNotifier.value, isNull);
  });

  test('a chosen language is applied, saved and restored', () async {
    FlutterSecureStorage.setMockInitialValues({});
    expect(await setLocalePreference(const Locale('en')), isTrue);
    expect(localeNotifier.value, const Locale('en'));

    localeNotifier.value = null;
    resetLocalePreferenceForTest();
    await loadPersistedLocale();
    expect(localeNotifier.value, const Locale('en'));
  });

  test('going back to the system language forgets the choice', () async {
    FlutterSecureStorage.setMockInitialValues({'ui.locale': 'pt'});
    await loadPersistedLocale();
    expect(localeNotifier.value, const Locale('pt'));

    await setLocalePreference(null);
    localeNotifier.value = const Locale('pt');
    resetLocalePreferenceForTest();
    await loadPersistedLocale();
    expect(localeNotifier.value, isNull);
  });

  test('an unsupported saved language is ignored', () async {
    FlutterSecureStorage.setMockInitialValues({'ui.locale': 'xx'});
    await loadPersistedLocale();
    expect(localeNotifier.value, isNull);
  });

  test('a choice made while the saved one loads is kept', () async {
    FlutterSecureStorage.setMockInitialValues({'ui.locale': 'pt'});
    final loading = loadPersistedLocale();
    await setLocalePreference(const Locale('en'));
    await loading;
    expect(localeNotifier.value, const Locale('en'));
  });

  test('the choice is stored under its own key', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await setLocalePreference(const Locale('pt'));
    expect(await const FlutterSecureStorage().read(key: 'ui.locale'), 'pt');
    await setLocalePreference(null);
    expect(await const FlutterSecureStorage().read(key: 'ui.locale'), isNull);
  });
}
