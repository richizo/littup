import 'dart:async';

import 'package:dartssh2/dartssh2.dart' show SSHAuthAbortError, SSHAuthFailError;
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/ssh/ssh_connection.dart';

class _Connection implements SshConnection {
  final List<Object> errors;
  var _calls = 0;
  _Connection(this.errors);

  @override
  Future<String> execute(String command) async => throw errors[_calls++];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<String> _detectionMessage(List<Object> errors) async {
  try {
    await HerdrClient(_Connection(errors)).listRunning();
  } on HerdrException catch (e) {
    return e.message;
  }
  fail('listRunning should throw');
}

void main() {
  const notFound = SshExitError(127);

  test('a rejected authentication on Tailscale SSH is identified', () {
    const banner = 'SSH-2.0-Tailscale';
    final rejected = SSHAuthFailError('rejected');

    expect(classifyConnectError(rejected, banner), isA<TailscaleSshAuthError>());
    expect(classifyConnectError(rejected, 'SSH-2.0-OpenSSH_9.6'), same(rejected));
    expect(classifyConnectError(rejected, null), same(rejected));
  });

  test('an authentication timeout on Tailscale SSH points to check mode', () {
    final timedOut = SSHAuthAbortError('Authentication timed out');
    final closed = SSHAuthAbortError('Connection closed before authentication');

    expect(classifyConnectError(timedOut, 'SSH-2.0-Tailscale'),
        isA<TailscaleSshAuthTimeout>());
    expect(classifyConnectError(closed, 'SSH-2.0-Tailscale'), same(closed));
    expect(classifyConnectError(timedOut, 'SSH-2.0-OpenSSH_9.6'), same(timedOut));
  });

  test('missing herdr shows the PATH hint without an error type', () async {
    final message = await _detectionMessage([notFound, notFound, notFound]);

    expect(message, contains('PATH'));
    expect(message, isNot(contains('(')));
  });

  test('exit 126 is reported as not executable', () async {
    final message = await _detectionMessage([const SshExitError(126), notFound, notFound]);

    expect(message, contains('permissão de execução'));
  });

  test('a later real failure wins over exit 126', () async {
    final message = await _detectionMessage(
      [const SshExitError(126), const SshExitError(1), notFound],
    );

    expect(message, contains('código 1'));
  });

  test('an earlier timeout is not hidden by a later 127', () async {
    final message = await _detectionMessage([TimeoutException('slow'), notFound, notFound]);

    expect(message, contains('TimeoutException'));
  });
}
