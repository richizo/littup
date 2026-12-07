import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/ssh/reconnecting_connection.dart';
import 'package:littup/ssh/ssh_connection.dart';

/// Algorithms that must never be offered: SHA-1 based or known weak.
const legacy = [
  'diffie-hellman-group1-sha1',
  'diffie-hellman-group14-sha1',
  'diffie-hellman-group-exchange-sha1',
  'ssh-rsa',
  'ssh-dss',
  'aes128-cbc',
  'aes192-cbc',
  'aes256-cbc',
  '3des-cbc',
  'arcfour',
  'hmac-md5',
  'hmac-sha1',
  'hmac-sha2-256-96',
  'hmac-sha2-512-96',
];

class _Socket implements SSHSocket {
  final _incoming = StreamController<Uint8List>();
  final _outgoing = StreamController<List<int>>();
  final sent = BytesBuilder();
  final _done = Completer<void>();

  _Socket() {
    _outgoing.stream.listen(sent.add);
  }

  void serve(List<int> bytes) => _incoming.add(Uint8List.fromList(bytes));

  @override
  Stream<Uint8List> get stream => _incoming.stream;

  @override
  StreamSink<List<int>> get sink => _outgoing.sink;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
    await _incoming.close();
  }

  @override
  void destroy() => unawaited(close());

  @override
  Future<void> flush() async {}
}

List<int> _nameList(List<String> names) {
  final bytes = utf8.encode(names.join(','));
  return [..._uint32(bytes.length), ...bytes];
}

List<int> _uint32(int value) => [
      value >> 24 & 0xff,
      value >> 16 & 0xff,
      value >> 8 & 0xff,
      value & 0xff,
    ];

/// A KEXINIT packet (RFC 4253 section 7.1) offering only [algorithm] lists.
List<int> _kexInit({
  required List<String> kex,
  required List<String> hostKey,
  required List<String> cipher,
  required List<String> mac,
}) {
  final payload = [
    20,
    ...List.filled(16, 7),
    ..._nameList(kex),
    ..._nameList(hostKey),
    ..._nameList(cipher),
    ..._nameList(cipher),
    ..._nameList(mac),
    ..._nameList(mac),
    ..._nameList(['none']),
    ..._nameList(['none']),
    ..._nameList([]),
    ..._nameList([]),
    0,
    ..._uint32(0),
  ];
  var padding = 8 - (payload.length + 5) % 8;
  if (padding < 4) padding += 8;
  return [
    ..._uint32(payload.length + padding + 1),
    padding,
    ...payload,
    ...List.filled(padding, 0),
  ];
}

Future<Object> _connectError(_Socket socket) async {
  try {
    await SshConnection.connect(
      host: const SshHost(hostname: 'example.test', username: 'user'),
      hostKeyStore: InMemoryHostKeyStore(),
      openSocket: (host, port) async => socket,
    );
  } catch (error) {
    return error;
  }
  fail('connect should fail');
}

void main() {
  test('no legacy algorithm is configured', () {
    final configured = [
      ...littupAlgorithms.kex,
      ...littupAlgorithms.hostkey,
      ...littupAlgorithms.cipher,
      ...littupAlgorithms.mac,
    ].map((algorithm) => algorithm.name);

    expect(configured, isNotEmpty);
    expect(configured.toSet().intersection(legacy.toSet()), isEmpty);
    expect(configured.where((name) => name.contains('cbc')), isEmpty);
    expect(configured.where((name) => name.contains('sha1')), isEmpty);
  });

  test('the proposal sent on the wire matches the configuration', () async {
    final socket = _Socket();
    final failure = _connectError(socket);
    socket.serve(utf8.encode('SSH-2.0-OpenSSH_9.6\r\n'));
    final last = littupAlgorithms.mac.last.name;
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!latin1.decode(socket.sent.toBytes()).contains(last)) {
      expect(DateTime.now().isBefore(deadline), isTrue,
          reason: 'the client never sent its key exchange proposal');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final wire = latin1.decode(socket.sent.toBytes());
    await socket.close();
    await failure.timeout(const Duration(seconds: 5));

    for (final name in [
      ...littupAlgorithms.kex,
      ...littupAlgorithms.hostkey,
      ...littupAlgorithms.cipher,
      ...littupAlgorithms.mac,
    ].map((algorithm) => algorithm.name)) {
      expect(wire, contains(name));
    }
    // Names are comma separated, so match whole entries only.
    final offered = RegExp(r'[a-z0-9@.\-]+')
        .allMatches(wire.replaceAll(',', ' '))
        .map((match) => match[0]);
    for (final name in legacy) {
      expect(offered, isNot(contains(name)), reason: name);
    }
  });

  test('a server offering only legacy algorithms gets a clear error', () async {
    final socket = _Socket();
    final failure = _connectError(socket);
    socket.serve(utf8.encode('SSH-2.0-OldServer_1.0\r\n'));
    socket.serve(_kexInit(
      kex: ['diffie-hellman-group14-sha1'],
      hostKey: ['ssh-rsa'],
      cipher: ['aes128-cbc'],
      mac: ['hmac-sha1'],
    ));

    final error = await failure.timeout(const Duration(seconds: 5));

    expect(error, isA<SshAlgorithmNegotiationError>());
    expect(isFatalConnectError(error), isTrue);
  });

  test('a key exchange failure reported by the server is recognised', () {
    final disconnect =
        SSHDisconnectError(3, 'no matching key exchange method found');

    expect(classifyConnectError(disconnect, 'SSH-2.0-OpenSSH_9.6'),
        isA<SshAlgorithmNegotiationError>());
    expect(classifyConnectError(SSHDisconnectError(11, 'bye'), null),
        isA<SSHDisconnectError>());
  });
}
