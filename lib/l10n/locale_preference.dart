import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:littup/l10n/app_localizations.dart';

/// null follows the system language.
final localeNotifier = ValueNotifier<Locale?>(null);

const _key = 'ui.locale';

// A choice made before the saved one is read must not be overwritten by it.
var _chosen = false;

Locale? _fromCode(String? code) {
  for (final locale in AppLocalizations.supportedLocales) {
    if (locale.languageCode == code) return locale;
  }
  return null;
}

@visibleForTesting
void resetLocalePreferenceForTest() => _chosen = false;

Future<void> loadPersistedLocale([FlutterSecureStorage? storage]) async {
  try {
    final code = await (storage ?? const FlutterSecureStorage()).read(key: _key);
    if (!_chosen) localeNotifier.value = _fromCode(code);
  } catch (_) {}
}

/// Applies the choice right away; returns false when it could not be saved,
/// in which case it only lasts until the app closes.
Future<bool> setLocalePreference(
  Locale? locale, [
  FlutterSecureStorage? storage,
]) async {
  _chosen = true;
  localeNotifier.value = locale;
  try {
    final store = storage ?? const FlutterSecureStorage();
    if (locale == null) {
      await store.delete(key: _key);
    } else {
      await store.write(key: _key, value: locale.languageCode);
    }
    return true;
  } catch (_) {
    return false;
  }
}
