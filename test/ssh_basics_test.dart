import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/hosts/host_connector.dart';
import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';
import 'package:littup/ssh/ssh_connection.dart';

void main() {
  group('SshHost', () {
    test('survives a JSON round trip and defaults the port', () {
      const host = SshHost(hostname: 'box.ts.net', port: 2222, username: 'me');

      final back = SshHost.fromJson(host.toJson());

      expect(back.key, 'me@box.ts.net:2222');
      expect(
        SshHost.fromJson({'hostname': 'h', 'username': 'u'}).port,
        22,
      );
    });
  });

  group('host key store', () {
    test('keeps pins per host and key type, and forgets them on request',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = SecureHostKeyStore();

      await store.put('h:22 (ssh-ed25519)', 'AAA');
      await store.put('h:22 (ssh-rsa)', 'BBB');

      expect(await store.get('h:22 (ssh-ed25519)'), 'AAA');
      expect(await store.get('h:22 (ssh-rsa)'), 'BBB');
      expect(await store.get('other:22 (ssh-ed25519)'), isNull);

      await store.remove('h:22 (ssh-ed25519)');

      expect(await store.get('h:22 (ssh-ed25519)'), isNull);
      expect(await store.get('h:22 (ssh-rsa)'), 'BBB');
    });

    test('the in-memory store behaves the same', () async {
      final store = InMemoryHostKeyStore();

      await store.put('k', 'v');
      expect(await store.get('k'), 'v');
      await store.remove('k');
      expect(await store.get('k'), isNull);
    });

    test('forgetting a host removes every key type but nothing else', () async {
      FlutterSecureStorage.setMockInitialValues({
        'known_host:h:22 (ssh-ed25519)': 'a',
        'known_host:h:22 (ssh-rsa)': 'b',
        'known_host:h:22 (ecdsa-sha2-nistp256)': 'c',
        'known_host:h:2222 (ssh-ed25519)': 'other port',
        'known_host:other:22 (ssh-ed25519)': 'other host',
      });
      final store = SecureHostKeyStore();

      await SecureHostRepository().removeHostKeyPins('h', 22);

      expect(await store.get('h:22 (ssh-ed25519)'), isNull);
      expect(await store.get('h:22 (ssh-rsa)'), isNull);
      expect(await store.get('h:22 (ecdsa-sha2-nistp256)'), isNull);
      expect(await store.get('h:2222 (ssh-ed25519)'), 'other port');
      expect(await store.get('other:22 (ssh-ed25519)'), 'other host');
    });
  });

  group('errors', () {
    test('a host key mismatch names both fingerprints', () {
      final error = HostKeyMismatchError(
        hostKey: 'h:22 (ssh-ed25519)',
        presented: 'NEW',
        pinned: 'OLD',
      );

      expect(error.toString(), allOf(contains('NEW'), contains('OLD')));
    });

    test('a failed command reports its exit code', () {
      expect(const SshExitError(127).toString(), contains('127'));
    });

    test('Tailscale errors keep their cause visible', () {
      expect(
        const TailscaleSshAuthError('denied').toString(),
        contains('denied'),
      );
      expect(const TailscaleSshAuthTimeout().toString(), contains('timed out'));
    });
  });

  group('reconnectDelay', () {
    test('grows with each attempt and stays within the cap plus jitter', () {
      final delays = [for (var i = 0; i < 12; i++) reconnectDelay(i)];

      for (var i = 1; i < delays.length; i++) {
        expect(delays[i], greaterThanOrEqualTo(delays[i - 1] - const Duration(milliseconds: 500)));
      }
      expect(delays.first, greaterThanOrEqualTo(const Duration(seconds: 1)));
      expect(delays.last, lessThanOrEqualTo(const Duration(milliseconds: 30500)));
    });
  });

  group('HostConnector.toSavedHost', () {
    test('trims the name and falls back to the hostname', () {
      final connector = HostConnector();

      final named = connector.toSavedHost(
        id: '1',
        name: '  Desk  ',
        hostname: 'h',
        port: 22,
        username: 'u',
      );
      final unnamed = connector.toSavedHost(
        id: '2',
        name: '   ',
        hostname: 'h',
        port: 22,
        username: 'u',
      );

      expect(named.name, 'Desk');
      expect(unnamed.name, 'h');
    });
  });

  group('SecureHostRepository', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    const first = SavedHost(
        id: '1', name: 'one', hostname: 'h1', port: 22, username: 'u');

    test('starts empty and keeps what is saved', () async {
      final repo = SecureHostRepository();
      expect(await repo.list(), isEmpty);

      await repo.upsert(first);
      await repo.upsert(first.copyWith(name: 'renamed'));
      await repo.upsert(
        const SavedHost(
            id: '2', name: 'two', hostname: 'h2', port: 22, username: 'u'),
      );

      final hosts = await repo.list();
      expect(hosts.map((h) => h.name), ['renamed', 'two']);

      await repo.remove('1');
      expect((await repo.list()).map((h) => h.id), ['2']);
    });

    test('ignores damaged entries instead of failing', () async {
      FlutterSecureStorage.setMockInitialValues({
        'hosts.v1': '[{"id":"1","hostname":"h","username":"u"},'
            '"junk",{"hostname":"missing id"}]',
      });

      final hosts = await SecureHostRepository().list();

      expect(hosts.map((h) => h.id), ['1']);
      expect(hosts.single.port, 22);
      expect(hosts.single.name, 'h');
    });

    test('treats unexpected stored data as an empty list', () async {
      for (final stored in ['', '{"a":1}']) {
        FlutterSecureStorage.setMockInitialValues({'hosts.v1': stored});

        expect(await SecureHostRepository().list(), isEmpty, reason: stored);
      }
    });

    test('keeps credentials per host and removes them together', () async {
      final repo = SecureHostRepository();
      await repo.putSecret('1', 'password', 'pw1');
      await repo.putSecret('1', 'key', 'key1');
      await repo.putSecret('2', 'password', 'pw2');

      final one = await repo.getSecret('1');
      expect((one.password, one.privateKey), ('pw1', 'key1'));

      await repo.removeSecret('1');

      final gone = await repo.getSecret('1');
      expect((gone.password, gone.privateKey), (null, null));
      expect((await repo.getSecret('2')).password, 'pw2');
    });
  });
}
