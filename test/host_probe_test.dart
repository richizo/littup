import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:littup/hosts/host_probe.dart';

class _FakeSocket implements Socket {
  @override
  void destroy() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  test('probeTcp returns latency with fake connector', () async {
    final latency = await probeTcp(
      'example.com',
      22,
      connector: (host, port, {Duration? timeout}) async {
        // Simulate instant success by returning a dynamic that
        // destroy() accepts; probeTcp only calls destroy().
        return _FakeSocket();
      },
    );
    expect(latency, isNotNull);
  });

  test('probeTcp returns null on error', () async {
    final latency = await probeTcp(
      'nope',
      22,
      connector: (host, port, {Duration? timeout}) async {
        throw SocketException('fail');
      },
    );
    expect(latency, isNull);
  });

  test('probeTcp returns null on timeout', () async {
    final latency = await probeTcp(
      'slow',
      22,
      timeout: const Duration(milliseconds: 10),
      connector: (host, port, {Duration? timeout}) async {
        await Future<void>.delayed(const Duration(seconds: 5));
        return _FakeSocket();
      },
    );
    expect(latency, isNull);
  });

  test('looksLikeMagicDns', () {
    expect(looksLikeMagicDns('host.ts.net'), isTrue);
    expect(looksLikeMagicDns('192.168.1.1'), isTrue);
    expect(looksLikeMagicDns('localhost'), isFalse);
  });

  test('ProbeController unknown until probed', () async {
    final c = ProbeController();
    expect(c.stateFor('x').value.status, ProbeStatus.checking);
    c.dispose();
  });
}


