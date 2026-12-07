import 'dart:async';

import 'package:dartssh2/dartssh2.dart';

import 'package:littup/ssh/ssh_connection.dart';

/// Errors that another attempt cannot fix. Retrying them would also count as
/// repeated failed logins on the server.
bool isFatalConnectError(Object error) =>
    error is HostKeyMismatchError ||
    error is SSHAuthFailError ||
    error is SSHHostkeyError ||
    // Servers that ban repeated logins drop the connection during auth.
    error is SSHAuthAbortError ||
    error is SshAlgorithmNegotiationError ||
    error is TailscaleSshAuthError ||
    error is TailscaleSshAuthTimeout;

/// Dials again on the next use after the underlying connection drops.
class ReconnectingConnection implements SshConnection {
  ReconnectingConnection(
    this._current,
    this._dial, {
    this.pingTimeout = const Duration(seconds: 10),
    this.openTimeout = const Duration(seconds: 20),
  });

  final Future<SshConnection> Function() _dial;
  final Duration pingTimeout;
  final Duration openTimeout;
  SshConnection _current;
  Future<SshConnection>? _pending;
  Object? _fatal;
  bool _closed = false;

  /// Runs [action] synchronously while the connection is up, so that a live
  /// connection behaves exactly like the one it wraps.
  Future<T> _use<T>(Future<T> Function(SshConnection) action) {
    if (_closed) return Future.error(StateError('connection closed'));
    if (_fatal case final error?) return Future.error(error);
    if (!_current.isClosed) return action(_current);
    return (_pending ??= _redial().whenComplete(() => _pending = null))
        .then(action);
  }

  Future<SshConnection> _redial() async {
    try {
      final next = await _dial();
      if (_closed) {
        await next.close();
        throw StateError('connection closed');
      }
      return _current = next;
    } catch (error) {
      // A pending Tailscale check can be approved later, so it is not kept.
      if (isFatalConnectError(error) && error is! TailscaleSshAuthTimeout) {
        _fatal = error;
      }
      rethrow;
    }
  }

  /// A network change can leave the socket open but dead, so ask the server.
  Future<void> checkAlive() async {
    final connection = _current;
    if (_closed || connection.isClosed) return;
    try {
      await connection.ping().timeout(pingTimeout);
    } catch (_) {
      await connection.close();
    }
  }

  @override
  SshHost get host => _current.host;

  @override
  bool get isClosed => _closed;

  @override
  Future<String> execute(String command) =>
      _use((connection) => connection.execute(command));

  @override
  Future<SSHSession> openPty({
    required String command,
    required int width,
    required int height,
  }) =>
      _use((connection) => connection
              .openPty(command: command, width: width, height: height)
              .timeout(openTimeout, onTimeout: () async {
            await connection.close();
            throw TimeoutException('PTY request timed out');
          }));

  @override
  Future<void> ping() => _use((connection) => connection.ping());

  @override
  Future<void> close() async {
    _closed = true;
    await _current.close();
  }
}
