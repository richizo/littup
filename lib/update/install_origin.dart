enum InstallOrigin {
  /// Installed by hand (or by this app's own updater): the app may install.
  sideload,

  /// Google Play or F-Droid: the store updates it; the app only points there.
  store,

  /// Unknown installer (alternative store, update manager): the app never
  /// installs, it opens the release page. Unknown errs on the safe side.
  other,
}

const playStoreUrl = 'https://play.google.com/store/apps/details?id=fyi.littup';
const fdroidUrl = 'https://f-droid.org/packages/fyi.littup';

InstallOrigin classifyInstaller(String? installer) {
  if (installer == null || installer.isEmpty) return InstallOrigin.sideload;
  if (installer == 'fyi.littup' ||
      installer == 'com.android.shell' ||
      installer.endsWith('.packageinstaller')) {
    return InstallOrigin.sideload;
  }
  if (installer == 'com.android.vending' || installer.startsWith('org.fdroid.')) {
    return InstallOrigin.store;
  }
  return InstallOrigin.other;
}

/// Store page to open for a `store` origin.
Uri storeUriFor(String? installer) =>
    Uri.parse((installer ?? '').startsWith('org.fdroid.') ? fdroidUrl : playStoreUrl);
