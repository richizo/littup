import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/update/apk_installer.dart';
import 'package:littup/update/update_error.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fyi.littup/update');
  final calls = <MethodCall>[];
  Object? Function(MethodCall)? handler;

  setUp(() {
    calls.clear();
    handler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler?.call(call);
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('forwards each call with no path argument', () async {
    handler = (call) => switch (call.method) {
      'canInstall' => true,
      'prepareTarget' => '/cache/updates/update.apk',
      _ => null,
    };
    final installer = MethodChannelApkInstaller();
    expect(await installer.canInstall(), isTrue);
    await installer.openInstallSettings();
    expect((await installer.prepareTarget()).path, '/cache/updates/update.apk');
    await installer.verify('0.1.10');
    await installer.install('0.1.10', sha256: 'ab', size: 7);
    await installer.clear();
    expect(calls.map((c) => c.method), [
      'canInstall',
      'openInstallSettings',
      'prepareTarget',
      'verify',
      'install',
      'clear',
    ]);
    expect(calls[3].arguments, {'versionName': '0.1.10'});
    expect(calls[4].arguments,
        {'versionName': '0.1.10', 'sha256': 'ab', 'size': 7});
    expect(calls.skip(5).single.arguments, isNull);
  });

  test('a null canInstall answer means no', () async {
    expect(await MethodChannelApkInstaller().canInstall(), isFalse);
  });

  test('prepareTarget without a path fails', () async {
    await expectLater(
      MethodChannelApkInstaller().prepareTarget(),
      throwsA(isA<ApkInstallException>()),
    );
  });

  const mapping = {
    'aborted': UpdateError.aborted,
    'blocked': UpdateError.blocked,
    'incompatible': UpdateError.incompatible,
    'storage': UpdateError.storage,
    'integrity': UpdateError.integrity,
    'unreadable': UpdateError.untrusted,
    'wrong_package': UpdateError.untrusted,
    'wrong_version': UpdateError.untrusted,
    'not_newer': UpdateError.untrusted,
    'wrong_signature': UpdateError.untrusted,
    'conflict': UpdateError.untrusted,
    'invalid': UpdateError.untrusted,
    'failed': UpdateError.unknown,
    'something_else': UpdateError.unknown,
  };
  for (final e in mapping.entries) {
    test('code ${e.key} maps to ${e.value.name}', () async {
      handler = (call) => throw PlatformException(code: e.key);
      await expectLater(
        MethodChannelApkInstaller().install('0.1.10', sha256: 'ab', size: 7),
        throwsA(
          isA<ApkInstallException>()
              .having((x) => x.code, 'code', e.key)
              .having((x) => x.error, 'error', e.value),
        ),
      );
    });
  }

  test('the native prompt notification reaches the callback', () async {
    final installer = MethodChannelApkInstaller();
    var shown = 0;
    installer.onPromptShown = () => shown++;
    Future<void> send(String method) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method)),
          (_) {},
        );
    await send('promptShown');
    await send('somethingElse');
    expect(shown, 1);
    installer.onPromptShown = null;
    await send('promptShown');
    expect(shown, 1);
  });
}
