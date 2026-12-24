import 'package:flutter_test/flutter_test.dart';

import 'package:littup/update/install_origin.dart';

void main() {
  const table = <String?, InstallOrigin>{
    null: InstallOrigin.sideload,
    '': InstallOrigin.sideload,
    'fyi.littup': InstallOrigin.sideload,
    'com.android.shell': InstallOrigin.sideload,
    'com.google.android.packageinstaller': InstallOrigin.sideload,
    'com.android.packageinstaller': InstallOrigin.sideload,
    'com.android.vending': InstallOrigin.store,
    'org.fdroid.fdroid': InstallOrigin.store,
    'org.fdroid.basic': InstallOrigin.store,
    'com.samsung.android.app.galaxyfinder': InstallOrigin.other,
    'dev.imranr.obtainium': InstallOrigin.other,
    'com.android.vendingx': InstallOrigin.other,
    'org.fdroidx': InstallOrigin.other,
  };

  for (final e in table.entries) {
    test('${e.key} is ${e.value.name}', () {
      expect(classifyInstaller(e.key), e.value);
    });
  }

  test('picks the store page by installer', () {
    expect(storeUriFor('com.android.vending').toString(), playStoreUrl);
    expect(storeUriFor('org.fdroid.fdroid').toString(), fdroidUrl);
    expect(storeUriFor(null).toString(), playStoreUrl);
  });
}
