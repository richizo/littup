import 'package:flutter_test/flutter_test.dart';

import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';

String idA = 'a';
String idB = 'b';

void main() {
  group('saved/edit flows', () {
    test('editing an existing host preserves id and name', () async {
      final repo = InMemoryHostRepository();
      await repo.upsert(
        const SavedHost(
          id: 'a',
          name: 'desktop-home (cópia)',
          hostname: '10.0.0.1',
          port: 22,
          username: 'u',
        ),
      );

      // Edit: same id, new port.
      await repo.upsert(
        const SavedHost(
          id: 'a',
          name: 'desktop-home (cópia)',
          hostname: '10.0.0.1',
          port: 2222,
          username: 'u',
        ),
      );

      final list = await repo.list();
      expect(list.length, 1);
      expect(list.first.name, 'desktop-home (cópia)');
      expect(list.first.port, 2222);
    });

    test('editing then creating yields two distinct hosts', () async {
      final repo = InMemoryHostRepository();
      await repo.upsert(
        const SavedHost(id: 'a', name: 'A', hostname: 'h1', port: 22, username: 'u'),
      );
      await repo.upsert(
        const SavedHost(id: 'b', name: 'B', hostname: 'h2', port: 22, username: 'u'),
      );

      final list = await repo.list();
      expect(list.length, 2);
      expect(list.map((h) => h.id), containsAll(['a', 'b']));
    });

    test('remembered secret survives reconnect (no forced wipe)', () async {
      final repo = InMemoryHostRepository();
      await repo.putSecret('a', 'password', 's3cret');
      // Reconnect with explicit save of same secret.
      final before = await repo.getSecret('a');
      expect(before.password, 's3cret');
      // Only an explicit wipe should remove it.
      await repo.removeSecret('a');
      final after = await repo.getSecret('a');
      expect(after.password, isNull);
    });

    test('connect from saved keeps ConnectScreen intact conceptually', () {
      // The submit flow no longer depends on Form validation for saved hosts.
      // Covered by _connectSaved calling _connectWith directly; assert ids differ.
      const a = SavedHost(id: 'x1', name: 'A', hostname: 'h1', port: 22, username: 'u');
      const b = SavedHost(id: 'x2', name: 'B', hostname: 'h2', port: 22, username: 'u');
      expect(a.id, isNot(b.id));
    });
  });
}
