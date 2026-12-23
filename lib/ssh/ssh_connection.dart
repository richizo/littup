import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// SSH connection over dartssh2.
// Supports direct SSH and Tailscale (same transport; Tailscale uses
// a tailnet IP / MagicDNS name as the SSH host).

class SshHost {
  final String hostname;
  final int port;
  final String username;

  const SshHost({
    required this.hostname,
    this.port = 22,
    required this.username,
  });

  String get key => '$username@$hostname:$port';

  Map<String, dynamic> toJson() => {
    'hostname': hostname,
    'port': port,
    'username': username,
  };

  factory SshHost.fromJson(Map<String, dynamic> json) => SshHost(
    hostname: json['hostname'] as String,
    port: (json['port'] as num?)?.toInt() ?? 22,
    username: json['username'] as String,
  );
}

/// Stores pinned host keys: {hostKey} -> SHA256 fingerprint (base64).
abstract class HostKeyStore {
  Future<String?> get(String hostKey);
  Future<void> put(String hostKey, String fingerprint);
  Future<void> remove(String hostKey);
}

class SecureHostKeyStore implements HostKeyStore {
  final FlutterSecureStorage _storage;
  SecureHostKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> get(String hostKey) =>
    _storage.read(key: 'known_host:$hostKey');

  @override
  Future<void> put(String hostKey, String fingerprint) =>
    _storage.write(key: 'known_host:$hostKey', value: fingerprint);

  @override
  Future<void> remove(String hostKey) =>
    _storage.delete(key: 'known_host:$hostKey');
}

class InMemoryHostKeyStore implements HostKeyStore {
  final Map<String, String> _map = {};
  @override
  Future<String?> get(String hostKey) async => _map[hostKey];
  @override
  Future<void> put(String hostKey, String fingerprint) async {
    _map[hostKey] = fingerprint;
  }

  @override
  Future<void> remove(String hostKey) async {
    _map.remove(hostKey);
  }
}

String fingerprintOf(String type, Uint8List fingerprint) =>
    utf8.decode(fingerprint);

/// Every name a host key pin can be stored under. `ssh-rsa` is only there for
/// pins written when older versions still negotiated it.
final hostKeyTypeNames = [
  for (final type in littupAlgorithms.hostkey) type.name,
  'ssh-rsa',
];

class HostKeyMismatchError implements Exception {
  final String hostKey;
  final String presented;
  final String pinned;
  HostKeyMismatchError({
    required this.hostKey,
    required this.presented,
    required this.pinned,
  });

  /// `host:port` of the pinned server, without the key type.
  String get hostPort => hostKey.substring(0, hostKey.lastIndexOf(' ('));

  @override
  String toString() =>
    'Host key mismatch for $hostKey (pinned $pinned, presented $presented)';
}

/// Authentication failed against Tailscale's built-in SSH server
/// (banner `SSH-2.0-Tailscale`), which authenticates by tailnet identity and
/// ignores passwords and keys.
class TailscaleSshAuthError implements Exception {
  final Object cause;
  const TailscaleSshAuthError(this.cause);
  @override
  String toString() => 'Tailscale SSH rejected authentication: $cause';
}

/// Tailscale SSH holds authentication open while its "check" mode waits for
/// approval in a browser, so the client times out instead of being rejected.
class TailscaleSshAuthTimeout implements Exception {
  const TailscaleSshAuthTimeout();
  @override
  String toString() => 'Tailscale SSH authentication timed out';
}

/// Dropped connections pass through: they say nothing about Tailscale SSH.
Object classifyConnectError(Object error, String? remoteVersion) {
  if (_isNegotiationFailure(error)) return SshAlgorithmNegotiationError(error);
  if (!(remoteVersion?.contains('Tailscale') ?? false)) return error;
  return switch (error) {
    SSHAuthFailError() => TailscaleSshAuthError(error),
    // dartssh2 distinguishes a timeout from a dropped connection only by text.
    SSHAuthAbortError(message: 'Authentication timed out') =>
      const TailscaleSshAuthTimeout(),
    _ => error,
  };
}

class SshExitError implements Exception {
  final int exitCode;
  const SshExitError(this.exitCode);
  @override
  String toString() => 'Command exited with code $exitCode';
}

/// What LittUP offers during key exchange, independent of the library
/// defaults. Left out on purpose: SHA-1 key exchange and `ssh-rsa` host keys,
/// CBC ciphers, `hmac-sha1`, `hmac-md5` and truncated MACs.
const littupAlgorithms = SSHAlgorithms(
  kex: [
    SSHKexType.mlkem768x25519,
    SSHKexType.x25519Rfc,
    SSHKexType.x25519,
    SSHKexType.nistp521,
    SSHKexType.nistp384,
    SSHKexType.nistp256,
    SSHKexType.dhGexSha256,
    SSHKexType.dh14Sha256,
  ],
  // Same order as dartssh2 3.x, so a host keeps presenting the key type that
  // is already pinned.
  hostkey: [
    SSHHostkeyType.ed25519,
    SSHHostkeyType.rsaSha512,
    SSHHostkeyType.rsaSha256,
    SSHHostkeyType.ecdsa521,
    SSHHostkeyType.ecdsa384,
    SSHHostkeyType.ecdsa256,
  ],
  cipher: [
    SSHCipherType.chacha20poly1305,
    SSHCipherType.aes256gcm,
    SSHCipherType.aes128gcm,
    SSHCipherType.aes256ctr,
    SSHCipherType.aes192ctr,
    SSHCipherType.aes128ctr,
  ],
  mac: [
    SSHMacType.hmacSha256Etm,
    SSHMacType.hmacSha512Etm,
    SSHMacType.hmacSha256,
    SSHMacType.hmacSha512,
  ],
);

/// The server and LittUP share no key exchange, host key, cipher or MAC
/// algorithm, typically because the server only offers legacy ones.
class SshAlgorithmNegotiationError implements Exception {
  final Object cause;
  const SshAlgorithmNegotiationError(this.cause);
  @override
  String toString() => 'No common SSH algorithms: $cause';
}

// RFC 4253 section 11.1: SSH_DISCONNECT_KEY_EXCHANGE_FAILED.
const _keyExchangeFailed = 3;

// The transport reports why it closed through SSHAuthAbortError.reason.
bool _isNegotiationFailure(Object error) => switch (error) {
      SSHAuthAbortError(:final reason?) => _isNegotiationFailure(reason),
      SSHInternalError(:final error) => _isNegotiationFailure(error),
      SSHDisconnectError(:final reasonCode) => reasonCode == _keyExchangeFailed,
      // dartssh2 reports its own side of a failed match as a plain StateError.
      StateError(:final message) => message.startsWith('No matching '),
      _ => false,
    };

class HostKeyVerdict {
  final bool trusted;
  final HostKeyMismatchError? mismatch;
  const HostKeyVerdict.trusted() : trusted = true, mismatch = null;
  const HostKeyVerdict.unpinned() : trusted = false, mismatch = null;
  const HostKeyVerdict.mismatch(HostKeyMismatchError this.mismatch)
    : trusted = false;
}

/// Decides whether a server's host key is accepted, pinning it on first use.
/// A server with a pin under any key type is never trusted for a new type
/// unless it is the same key: otherwise an attacker could offer only a type
/// that is not pinned yet.
@visibleForTesting
Future<HostKeyVerdict> judgeHostKey({
  required HostKeyStore store,
  required String hostPort,
  required String type,
  required String presented,
  required bool requirePinned,
}) async {
  final hostKey = '$hostPort ($type)';
  final pinned = await store.get(hostKey);
  if (pinned != null) {
    return pinned == presented
        ? const HostKeyVerdict.trusted()
        : HostKeyVerdict.mismatch(
            HostKeyMismatchError(
              hostKey: hostKey,
              presented: presented,
              pinned: pinned,
            ),
          );
  }
  final others = await _pinsUnderOtherTypes(store, hostPort, type);
  if (others.isEmpty) {
    // Unattended redials must never trust a key on first use.
    if (requirePinned) return const HostKeyVerdict.unpinned();
    await store.put(hostKey, presented);
    return const HostKeyVerdict.trusted();
  }
  if (others.any((pin) => pin.fingerprint == presented)) {
    // The same key under another name, such as rsa-sha2-256 and -512.
    await store.put(hostKey, presented);
    return const HostKeyVerdict.trusted();
  }
  return HostKeyVerdict.mismatch(
    HostKeyMismatchError(
      hostKey: others.first.hostKey,
      presented: presented,
      pinned: others.first.fingerprint,
    ),
  );
}

Future<List<({String hostKey, String fingerprint})>> _pinsUnderOtherTypes(
  HostKeyStore store,
  String hostPort,
  String type,
) async {
  final pins = <({String hostKey, String fingerprint})>[];
  for (final other in hostKeyTypeNames) {
    if (other == type) continue;
    final hostKey = '$hostPort ($other)';
    final fingerprint = await store.get(hostKey);
    if (fingerprint != null) pins.add((hostKey: hostKey, fingerprint: fingerprint));
  }
  return pins;
}

Future<SSHSocket> _openSocket(String host, int port) =>
    SSHSocket.connect(host, port, timeout: const Duration(seconds: 15));

class SshConnection {
  final SshHost host;
  final SSHClient _client;

  SshConnection._(this.host, this._client);

  /// Connects with TOFU host-key pinning: first connect stores the
  /// fingerprint; changes abort with [HostKeyMismatchError] before authentication.
  /// [onHostKeyMismatch] is called before aborting so the UI can show
  /// pinned-vs-presented fingerprints; its return is ignored and the
  /// connection always aborts on mismatch (never auto-accepts).
  static Future<SshConnection> connect({
    required SshHost host,
    String? password,
    String? privateKeyPem,
    String? passphrase,
    HostKeyStore? hostKeyStore,
    Future<bool> Function(String presented, String pinned)? onHostKeyMismatch,
    bool requirePinned = false,
    @visibleForTesting
    Future<SSHSocket> Function(String host, int port) openSocket = _openSocket,
  }) async {
    final store = hostKeyStore ?? SecureHostKeyStore();
    final socket = await openSocket(host.hostname, host.port);
    SSHClient? client;
    HostKeyMismatchError? mismatch;
    try {
      final identities = <SSHIdentity>[];
      if (privateKeyPem != null && privateKeyPem.isNotEmpty) {
        for (final pair in SSHKeyPair.fromPem(privateKeyPem, passphrase)) {
          identities.add(pair);
        }
      }
      client = SSHClient(
        socket,
        username: host.username,
        algorithms: littupAlgorithms,
        identities: identities.isNotEmpty ? identities : null,
        onPasswordRequest: password == null ? null : () async => password,
        onVerifyHostKey: (String type, Uint8List fingerprint) async {
          final presented = fingerprintOf(type, fingerprint);
          final verdict = await judgeHostKey(
            store: store,
            hostPort: '${host.hostname}:${host.port}',
            type: type,
            presented: presented,
            requirePinned: requirePinned,
          );
          if (verdict.mismatch case final found?) {
            mismatch = found;
            if (onHostKeyMismatch != null) {
              await onHostKeyMismatch(found.presented, found.pinned);
            }
          }
          return verdict.trusted;
        },
        handshakeTimeout: const Duration(seconds: 15),
        authTimeout: const Duration(seconds: 30),
        keepAliveInterval: const Duration(seconds: 15),
      );
      await client.authenticated;
      return SshConnection._(host, client);
    } catch (error, stackTrace) {
      final remoteVersion = client?.remoteVersion;
      try {
        await client?.close();
      } catch (_) {}
      try {
        socket.destroy();
      } catch (_) {}
      if (mismatch case final error?) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      Error.throwWithStackTrace(
        classifyConnectError(error, remoteVersion),
        stackTrace,
      );
    }
  }

  // No `environment:` on exec/PTY requests: sshd rejects `env` channel
  // requests for variables outside AcceptEnv (e.g. TERM), which makes
  // dartssh2 throw SSHChannelRequestError. The PTY type carries TERM.

  /// Non-interactive exec (no PTY), 10s timeout. Returns stdout only
  /// (stderr is discarded) so JSON parsing is not polluted.
  Future<String> execute(String command) async {
    final result = await _client
        .runWithResult(
          command,
          stdout: true,
          stderr: false,
        )
        .timeout(const Duration(seconds: 10));
    final code = result.exitCode;
    if (code != null && code != 0) {
      throw SshExitError(code);
    }
    return utf8.decode(result.stdout, allowMalformed: true);
  }

  Future<SSHSession> openPty({
    required String command,
    required int width,
    required int height,
  }) {
    return _client.execute(
      command,
      pty: SSHPtyConfig(
        type: 'xterm-256color',
        width: width,
        height: height,
      ),
    );
  }

  bool get isClosed => _client.isClosed;

  Future<void> ping() => _client.ping();

  Future<void> close() async {
    try {
      await _client.close();
    } catch (_) {
      // Closing a dead socket can fail; there is nothing left to release.
    }
  }
}

/// Exponential backoff for reconnect: base 1s, cap 30s, jitter 500ms.
Duration reconnectDelay(int attempt) {
  final ms = (1 << attempt.clamp(0, 5)) * 1000;
  final capped = ms.clamp(1000, 30000);
  return Duration(milliseconds: capped + (attempt * 100 % 500));
}
