import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/hosts/host_repository.dart';
import 'package:littup/ssh/ssh_connection.dart';

const _hostPort = 'box.ts.net:22';

Future<HostKeyVerdict> _judge(
  HostKeyStore store,
  String type,
  String fingerprint, {
  bool requirePinned = false,
}) => judgeHostKey(
  store: store,
  hostPort: _hostPort,
  type: type,
  presented: fingerprint,
  requirePinned: requirePinned,
);

void main() {
  test('the first key of a new server is pinned and trusted', () async {
    final store = InMemoryHostKeyStore();

    final verdict = await _judge(store, 'ssh-ed25519', 'SHA256:a');

    expect(verdict.trusted, isTrue);
    expect(await store.get('$_hostPort (ssh-ed25519)'), 'SHA256:a');
  });

  test('an unattended redial never pins a new server', () async {
    final store = InMemoryHostKeyStore();

    final verdict = await _judge(
      store,
      'ssh-ed25519',
      'SHA256:a',
      requirePinned: true,
    );

    expect(verdict.trusted, isFalse);
    expect(verdict.mismatch, isNull);
    expect(await store.get('$_hostPort (ssh-ed25519)'), isNull);
  });

  test('a changed key of the pinned type is a mismatch', () async {
    final store = InMemoryHostKeyStore();
    await store.put('$_hostPort (ssh-ed25519)', 'SHA256:a');

    final verdict = await _judge(store, 'ssh-ed25519', 'SHA256:evil');

    expect(verdict.trusted, isFalse);
    expect(verdict.mismatch?.pinned, 'SHA256:a');
    expect(verdict.mismatch?.presented, 'SHA256:evil');
  });

  test('an unpinned key type cannot replace a pinned server key', () async {
    final store = InMemoryHostKeyStore();
    await store.put('$_hostPort (ssh-ed25519)', 'SHA256:a');

    for (final requirePinned in [false, true]) {
      final verdict = await _judge(
        store,
        'ecdsa-sha2-nistp256',
        'SHA256:evil',
        requirePinned: requirePinned,
      );

      expect(verdict.trusted, isFalse, reason: 'requirePinned $requirePinned');
      expect(verdict.mismatch?.hostKey, '$_hostPort (ssh-ed25519)');
      expect(verdict.mismatch?.pinned, 'SHA256:a');
    }
    expect(await store.get('$_hostPort (ecdsa-sha2-nistp256)'), isNull);
  });

  test('the same RSA key under another signature name is trusted', () async {
    final store = InMemoryHostKeyStore();
    await store.put('$_hostPort (rsa-sha2-512)', 'SHA256:rsa');

    final verdict = await _judge(
      store,
      'rsa-sha2-256',
      'SHA256:rsa',
      requirePinned: true,
    );

    expect(verdict.trusted, isTrue);
    expect(await store.get('$_hostPort (rsa-sha2-256)'), 'SHA256:rsa');
  });

  test('a key already pinned under any other type is trusted', () async {
    final store = InMemoryHostKeyStore();
    await store.put('$_hostPort (ssh-ed25519)', 'SHA256:a');
    await store.put('$_hostPort (rsa-sha2-256)', 'SHA256:rsa');

    final verdict = await _judge(store, 'rsa-sha2-512', 'SHA256:rsa');

    expect(verdict.trusted, isTrue);
  });

  test('a pin from before the RSA signature names carries over', () async {
    final store = InMemoryHostKeyStore();
    await store.put('$_hostPort (ssh-rsa)', 'SHA256:rsa');

    final verdict = await _judge(
      store,
      'rsa-sha2-512',
      'SHA256:rsa',
      requirePinned: true,
    );

    expect(verdict.trusted, isTrue);
  });

  test('another server on the same host name is not affected', () async {
    final store = InMemoryHostKeyStore();
    await store.put('$_hostPort (ssh-ed25519)', 'SHA256:a');

    final verdict = await judgeHostKey(
      store: store,
      hostPort: 'box.ts.net:2222',
      type: 'ecdsa-sha2-nistp256',
      presented: 'SHA256:b',
      requirePinned: false,
    );

    expect(verdict.trusted, isTrue);
  });

  test('a mismatch names the server without the key type', () {
    final error = HostKeyMismatchError(
      hostKey: 'fe80::1:22 (ssh-ed25519)',
      presented: 'x',
      pinned: 'y',
    );

    expect(error.hostPort, 'fe80::1:22');
  });

  test('forgetting a server removes the pins of every key type', () async {
    FlutterSecureStorage.setMockInitialValues({
      for (final type in hostKeyTypeNames) 'known_host:$_hostPort ($type)': 'x',
      'known_host:other:22 (ssh-ed25519)': 'keep',
    });

    await SecureHostRepository().removeHostKeyPins('box.ts.net', 22);

    final store = SecureHostKeyStore();
    for (final type in hostKeyTypeNames) {
      expect(await store.get('$_hostPort ($type)'), isNull, reason: type);
    }
    expect(await store.get('other:22 (ssh-ed25519)'), 'keep');
  });

  test('every key type a server can negotiate has a pin name', () {
    expect(
      hostKeyTypeNames,
      containsAll([
        'ssh-ed25519',
        'ecdsa-sha2-nistp256',
        'ecdsa-sha2-nistp384',
        'ecdsa-sha2-nistp521',
        'rsa-sha2-256',
        'rsa-sha2-512',
        'ssh-rsa',
      ]),
    );
  });
}
