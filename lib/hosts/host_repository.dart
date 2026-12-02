import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:littup/hosts/saved_host.dart';

abstract class HostRepository {
  Future<List<SavedHost>> list();
  Future<void> upsert(SavedHost host);
  Future<void> remove(String id);

  /// Secrets are never logged. Stored only when the user opts in.
  Future<HostSecret> getSecret(String id);
  /// Sets one credential, or deletes that credential when [value] is null.
  Future<void> putSecret(String id, String kind, String? value);
  Future<void> removeSecret(String id);
}

/// Secrets stored under `secret.<id>.<kind>` keys.
class HostSecret {
  final String? password;
  final String? privateKey;
  const HostSecret({this.password, this.privateKey});
}

class SecureHostRepository implements HostRepository {
  final FlutterSecureStorage _storage;
  SecureHostRepository([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _hostsKey = 'hosts.v1';

  @override
  Future<List<SavedHost>> list() async {
    final raw = await _storage.read(key: _hostsKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    final result = <SavedHost>[];
    for (final e in decoded) {
      if (e is! Map) continue;
      try {
        result.add(SavedHost.fromJson(Map<String, dynamic>.from(e)));
      } catch (_) {}
    }
    return result;
  }

  Future<void> _write(List<SavedHost> hosts) async {
    await _storage.write(
      key: _hostsKey,
      value: jsonEncode(hosts.map((h) => h.toJson()).toList()),
    );
  }

  @override
  Future<void> upsert(SavedHost host) async {
    final hosts = await list();
    final idx = hosts.indexWhere((h) => h.id == host.id);
    if (idx >= 0) {
      hosts[idx] = host;
    } else {
      hosts.add(host);
    }
    await _write(hosts);
  }

  @override
  Future<void> remove(String id) async {
    final hosts = await list();
    hosts.removeWhere((h) => h.id == id);
    await _write(hosts);
  }

  @override
  Future<HostSecret> getSecret(String id) async {
    final password = await _storage.read(key: 'secret.$id.password');
    final key = await _storage.read(key: 'secret.$id.key');
    return HostSecret(password: password, privateKey: key);
  }

  @override
  Future<void> putSecret(String id, String kind, String? value) {
    final key = 'secret.$id.$kind';
    return value == null
        ? _storage.delete(key: key)
        : _storage.write(key: key, value: value);
  }

  @override
  Future<void> removeSecret(String id) async {
    await _storage.delete(key: 'secret.$id.password');
    await _storage.delete(key: 'secret.$id.key');
  }

  /// Removes pinned host keys for a host (all known key types).
  Future<void> removeHostKeyPins(String hostname, int port) async {
    final base = '$hostname:$port';
    for (final t in [
      'ssh-rsa',
      'ssh-ed25519',
      'ecdsa-sha2-nistp256',
      'ecdsa-sha2-nistp384',
      'ecdsa-sha2-nistp521',
    ]) {
      await _storage.delete(key: 'known_host:$base ($t)');
    }
  }
}

class InMemoryHostRepository implements HostRepository {
  final List<SavedHost> _hosts = [];
  final Map<String, String> _secrets = {};

  @override
  Future<List<SavedHost>> list() async => List.unmodifiable(_hosts);

  @override
  Future<void> upsert(SavedHost host) async {
    final idx = _hosts.indexWhere((h) => h.id == host.id);
    if (idx >= 0) {
      _hosts[idx] = host;
    } else {
      _hosts.add(host);
    }
  }

  @override
  Future<void> remove(String id) async {
    _hosts.removeWhere((h) => h.id == id);
  }

  @override
  Future<HostSecret> getSecret(String id) async {
    final password = _secrets['$id.password'];
    final key = _secrets['$id.key'];
    return HostSecret(password: password, privateKey: key);
  }

  @override
  Future<void> putSecret(String id, String kind, String? value) async {
    final key = '$id.$kind';
    if (value == null) {
      _secrets.remove(key);
    } else {
      _secrets[key] = value;
    }
  }

  @override
  Future<void> removeSecret(String id) async {
    _secrets.removeWhere((k, _) => k.startsWith('$id.'));
  }
}
