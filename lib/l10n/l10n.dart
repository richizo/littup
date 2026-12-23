import 'package:material_ui/material_ui.dart';

import 'package:littup/l10n/app_localizations.dart';

export 'package:littup/l10n/app_localizations.dart';

extension L10nContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

// The generated AppLocalizations.localizationsDelegates carries the Material
// delegates of flutter_localizations, which the material_ui widgets do not
// find (no MaterialLocalizations for pt).
final List<LocalizationsDelegate<dynamic>> littupLocalizationsDelegates = [
  AppLocalizations.delegate,
  ...GlobalMaterialLocalizations.delegates,
];
