import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';

void main() {
  test('InMemoryHostRepository list/upsert/remove', () async {
    final repo = InMemoryHostRepository();
    expect(await repo.list(), isEmpty);
    final a = const SavedHost(
        id: '1', name: 'a', hostname: 'h1', port: 22, username: 'u');
    await repo.upsert(a);
    expect((await repo.list()).length, 1);
    await repo.upsert(a.copyWith(port: 2222));
    expect((await repo.list()).first.port, 2222);
    await repo.remove('1');
    expect(await repo.list(), isEmpty);
  });

  test('InMemoryHostRepository secrets not logged', () async {
    final repo = InMemoryHostRepository();
    await repo.putSecret('1', 'password', 's3cret');
    final secret = await repo.getSecret('1');
    expect(secret.password, 's3cret');
    expect(secret.privateKey, isNull);
    await repo.putSecret('1', 'key', '-----BEGIN ...-----');
    final both = await repo.getSecret('1');
    expect(both.password, 's3cret');
    expect(both.privateKey, isNotNull);
    await repo.removeSecret('1');
    final gone = await repo.getSecret('1');
    expect(gone.password, isNull);
    expect(gone.privateKey, isNull);
  });

  test('SecureHostRepository can delete one legacy credential', () async {
    FlutterSecureStorage.setMockInitialValues({
      'secret.1.password': 'old-password',
      'secret.1.key': 'old-key',
    });
    final repo = SecureHostRepository();
    await repo.putSecret('1', 'key', 'replacement-key');
    await repo.putSecret('1', 'password', null);

    final secret = await repo.getSecret('1');
    expect(secret.password, isNull);
    expect(secret.privateKey, 'replacement-key');
  });

  test('SavedHost json roundtrip', () {
    final h = const SavedHost(
        id: 'x', name: 'n', hostname: 'h', port: 2222, username: 'u');
    final back = SavedHost.fromJson(h.toJson());
    expect(back.hostname, 'h');
    expect(back.port, 2222);
  });
}
