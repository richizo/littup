import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/hook_service.dart';

const blocked = HerdrWorkspaceInfo(
  id: 'agent',
  name: 'review',
  tabCount: 1,
  state: HerdrAgentState.blocked,
);
const working = HerdrWorkspaceInfo(
  id: 'agent',
  name: 'review',
  tabCount: 1,
  state: HerdrAgentState.working,
);
const interval = Duration(seconds: 15);

class _Herdr implements HerdrClient {
  var calls = 0;
  Future<List<HerdrWorkspaceInfo>> Function() next = () async => [blocked];

  @override
  Future<List<HerdrWorkspaceInfo>> listWorkspaces() {
    calls++;
    return next();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Herdr herdr;
  late ValueNotifier<List<HerdrWorkspaceInfo>> sink;
  late List<String> notifications;
  late List<(String, String)> messages;
  late HookService service;

  setUp(() {
    herdr = _Herdr();
    sink = ValueNotifier([]);
    notifications = [];
    messages = [];
    service = HookService(
      herdr: herdr,
      sink: sink,
      notify: (id, title, body) async {
        messages.add((title, body));
        notifications.add(id);
      },
      blockedMessage: (workspace) => (title: 'title', body: 'body $workspace'),
    );
  });

  tearDown(() {
    service.dispose();
    sink.dispose();
  });

  testWidgets('start polls immediately without alerting for existing blocks', (
    tester,
  ) async {
    service.start();
    service.start();
    expect(herdr.calls, 1);
    await tester.pump();
    expect(sink.value, [blocked]);
    expect(notifications, isEmpty);

    await tester.pump(interval);
    expect(herdr.calls, 2);
    expect(notifications, isEmpty);

    herdr.next = () async => [working];
    await tester.pump(interval);
    herdr.next = () async => [blocked];
    await tester.pump(interval);
    await tester.pump(interval);

    expect(sink.value, [blocked]);
    expect(notifications, ['agent']);
    expect(messages, [('title', 'body review')]);
    service.stop();
  });

  testWidgets('stop cancels periodic polling and restart refreshes silently', (
    tester,
  ) async {
    herdr.next = () async => [working];
    service.start();
    await tester.pump();
    expect(sink.value, [working]);

    service.stop();
    herdr.next = () async => [blocked];
    await tester.pump(interval * 2);
    expect(herdr.calls, 1);
    expect(sink.value, [working]);

    service.start();
    await tester.pump();
    expect(herdr.calls, 2);
    expect(sink.value, [blocked]);
    expect(notifications, isEmpty);
    service.stop();
  });

  testWidgets('restart waits for an in-flight poll and ignores its result', (
    tester,
  ) async {
    final inFlight = Completer<List<HerdrWorkspaceInfo>>();
    herdr.next = () => inFlight.future;
    service.start();
    service.stop();

    herdr.next = () async => [working];
    service.start();
    await tester.pump(interval);
    expect(herdr.calls, 1);

    final published = <List<HerdrWorkspaceInfo>>[];
    sink.addListener(() => published.add(sink.value));
    inFlight.complete([blocked]);
    await tester.pump();
    expect(herdr.calls, 2);
    expect(published, [
      [working]
    ]);
    expect(notifications, isEmpty);
    service.stop();
  });
}
