import 'dart:async';

import 'package:dartssh2/dartssh2.dart' show SSHAuthFailError;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/ssh/reconnecting_connection.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/terminal_screen.dart';

class _Conn implements SshConnection {
  bool closed = false;
  bool hang = false;

  @override
  bool get isClosed => closed;

  @override
  Future<String> execute(String command) async => 'ok';

  @override
  Future<void> ping() => hang ? Completer<void>().future : Future.value();

  @override
  Future<void> close() async => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: littupThemes.first.toThemeData(),
      home: home,
    );

void main() {
  group('ReconnectingConnection', () {
    test('reconnects once for concurrent callers after a drop', () async {
      final first = _Conn()..closed = true;
      var dials = 0;
      final connection = ReconnectingConnection(first, () async {
        dials++;
        return _Conn();
      });

      await Future.wait([connection.execute('a'), connection.execute('b')]);

      expect(dials, 1);
    });

    test('does not dial again after authentication fails', () async {
      var dials = 0;
      final connection = ReconnectingConnection(_Conn()..closed = true, () async {
        dials++;
        throw SSHAuthFailError('no');
      });

      await expectLater(connection.execute('a'), throwsA(isA<SSHAuthFailError>()));
      await expectLater(connection.execute('a'), throwsA(isA<SSHAuthFailError>()));

      expect(dials, 1);
    });

    test('closes a connection that arrives after close', () async {
      final gate = Completer<SshConnection>();
      final connection =
          ReconnectingConnection(_Conn()..closed = true, () => gate.future);
      final pending = expectLater(connection.execute('a'), throwsStateError);
      await connection.close();
      final late = _Conn();
      gate.complete(late);
      await pending;

      expect(late.closed, isTrue);
    });

    test('keeps no verdict for a pending Tailscale check', () async {
      var dials = 0;
      final connection = ReconnectingConnection(_Conn()..closed = true, () async {
        dials++;
        throw const TailscaleSshAuthTimeout();
      });

      for (var i = 0; i < 2; i++) {
        await expectLater(
          connection.execute('a'),
          throwsA(isA<TailscaleSshAuthTimeout>()),
        );
      }

      expect(dials, 2);
    });

    test('drops a connection that stops answering', () async {
      final silent = _Conn()..hang = true;
      final connection = ReconnectingConnection(
        silent,
        () async => _Conn(),
        pingTimeout: const Duration(milliseconds: 10),
      );

      await connection.checkAlive();

      expect(silent.closed, isTrue);
    });
  });

  group('TerminalScreen', () {
    late List<Completer<bool>> ends;

    Future<void> pumpScreen(WidgetTester tester) async {
      ends = [];
      await tester.pumpWidget(_app(TerminalScreen(
        title: 't',
        openSession: (terminal) async {
          final end = Completer<bool>();
          ends.add(end);
          return TerminalBridge(write: (_) {}, lost: end.future);
        },
      )));
      await tester.pump();
    }

    testWidgets('reopens the session when the connection is lost', (tester) async {
      await pumpScreen(tester);
      ends.single.complete(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));

      expect(ends.length, 2);
      expect(find.text('Session closed'), findsNothing);
    });

    testWidgets('offers to reconnect when the session ends', (tester) async {
      await pumpScreen(tester);
      ends.single.complete(false);
      await tester.pump();

      expect(find.text('Session closed'), findsOneWidget);
      expect(ends.length, 1);

      await tester.tap(find.text('Reconnect'));
      await tester.pump();
      await tester.pump();

      expect(ends.length, 2);
      expect(find.text('Session closed'), findsNothing);
    });

    testWidgets('stops automatic reopening after repeated drops', (tester) async {
      await pumpScreen(tester);
      for (var i = 0; i < 5 && !ends.last.isCompleted; i++) {
        ends.last.complete(true);
        await tester.pump();
        await tester.pump(const Duration(seconds: 10));
      }

      expect(ends.length, 4);
      expect(find.text('Session closed'), findsOneWidget);
    });

    testWidgets('try again works after the last attempt fails', (tester) async {
      var opens = 0;
      await tester.pumpWidget(_app(TerminalScreen(
        title: 't',
        openSession: (terminal) async {
          opens++;
          throw StateError('down');
        },
      )));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
      expect(opens, 4);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(opens, 5);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
    });

    testWidgets('does not retry a fatal error', (tester) async {
      var opens = 0;
      await tester.pumpWidget(_app(TerminalScreen(
        title: 't',
        describeError: (_) => 'readable',
        isFatal: (_) => true,
        openSession: (terminal) async {
          opens++;
          throw StateError('raw');
        },
      )));
      await tester.pump(const Duration(seconds: 10));

      expect(opens, 1);
      expect(find.text('readable'), findsOneWidget);
    });
  });
}
