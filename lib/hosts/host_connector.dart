import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hosts/saved_host.dart';
import 'package:littup/ssh/ssh_connection.dart';

class ConnectResult {
  final SshConnection connection;
  final HerdrPrefix prefix;
  final List<HerdrSessionInfo> sessions;

  const ConnectResult({
    required this.connection,
    required this.prefix,
    required this.sessions,
  });
}

typedef HostKeyMismatchHandler = Future<bool> Function(
  String presented,
  String pinned,
);

/// Extracted SSH connect flow: pinning, prefix load, session list.
/// Behavior unchanged from the former `_connect` body.
class HostConnector {
  final HostKeyMismatchHandler? onMismatch;

  HostConnector({this.onMismatch});

  Future<ConnectResult> connect({
    required String hostname,
    required int port,
    required String username,
    String? password,
    String? privateKeyPem,
    HostKeyStore? hostKeyStore,
  }) async {
    final host = SshHost(hostname: hostname, port: port, username: username);
    final conn = await SshConnection.connect(
      host: host,
      password: password,
      privateKeyPem: privateKeyPem,
      hostKeyStore: hostKeyStore,
      onHostKeyMismatch: onMismatch,
    );
    try {
      final herdr = HerdrClient(conn);
      final prefix = await herdr.loadPrefix();
      final sessions = await herdr.listRunning();
      return ConnectResult(connection: conn, prefix: prefix, sessions: sessions);
    } catch (_) {
      await conn.close();
      rethrow;
    }
  }

  /// SSH only, for reconnecting a host the user already connected to.
  Future<SshConnection> redial({
    required SshHost host,
    String? password,
    String? privateKeyPem,
  }) =>
      SshConnection.connect(
        host: host,
        password: password,
        privateKeyPem: privateKeyPem,
        onHostKeyMismatch: onMismatch,
        requirePinned: true,
      );

  SavedHost toSavedHost({
    required String id,
    required String name,
    required String hostname,
    required int port,
    required String username,
  }) {
    final n = name.trim().isEmpty ? hostname : name.trim();
    return SavedHost(id: id, name: n, hostname: hostname, port: port, username: username);
  }
}
