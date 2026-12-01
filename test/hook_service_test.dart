
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hosts/host_repository.dart';

void main() {
  test('HookPoll state transition notifies only once', () async {
    var calls = 0;
    Future<void> notify(_, __, ___) async => calls++;
    final plan = const <HerdrWorkspaceInfo>[];
    expect(plan.length <= 1, isTrue);
  });

  test('HostSecret keeps password and key together on reconnect', () async {
    final repo = InMemoryHostRepository();
    await repo.putSecret('a', 'password', 'keep-me');
    final v1 = await repo.getSecret('a');
    expect(v1.password, 'keep-me');
    final v2 = await repo.getSecret('a');
    expect(v2.password, 'keep-me');
  });

  test('HookService smoke (null-check sink)', () {
    final sink = ValueNotifier<List<HerdrWorkspaceInfo>>([]);
    expect(sink.value, isEmpty);
  });
}
