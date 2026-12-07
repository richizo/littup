import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/ssh/ssh_connection.dart';

class _Connection implements SshConnection {
  final Map<String, Object> replies;
  final commands = <String>[];

  _Connection(this.replies);

  @override
  Future<String> execute(String command) async {
    commands.add(command);
    final reply = replies[command];
    if (reply is String) return reply;
    throw reply ?? StateError('unexpected command: $command');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _workspaceList = HerdrClient.remoteCommand('herdr workspace list');

void main() {
  group('loadPrefix', () {
    const config = 'cat ~/.config/herdr/config.toml';

    test('reads one or several prefixes from the host configuration', () async {
      final single =
          await HerdrClient(_Connection({config: '[keys]\nprefix = "ctrl+a"'}))
              .loadPrefix();
      final several = await HerdrClient(
        _Connection({config: 'prefix = ["ctrl+space", "ctrl+s"]'}),
      ).loadPrefix();

      expect(single.prefixes, ['ctrl+a']);
      expect(single.firstPrefixBytes, [0x01]);
      expect(several.prefixes, ['ctrl+space', 'ctrl+s']);
      expect(several.firstPrefixBytes, [0x00]);
    });

    test('falls back to ctrl+b when the file is missing or has no prefix',
        () async {
      final missing =
          await HerdrClient(_Connection({config: const SshExitError(1)}))
              .loadPrefix();
      final empty = await HerdrClient(_Connection({config: '[ui]\n'}))
          .loadPrefix();

      expect(missing.prefixes, ['ctrl+b']);
      expect(empty.prefixes, ['ctrl+b']);
    });

    test('rejects prefixes that have no byte sequence', () {
      for (final prefix in ['alt+b', 'ctrl+!', 'ctrl+f1', 'b']) {
        expect(
          () => HerdrPrefix(prefixes: [prefix]).firstPrefixBytes,
          throwsFormatException,
          reason: prefix,
        );
      }
    });
  });

  group('server output', () {
    test('malformed workspace output is reported, not thrown raw', () async {
      for (final output in ['not json', '[]', '{"workspaces": 3}']) {
        final client = HerdrClient(_Connection({_workspaceList: output}));

        await expectLater(
          client.listWorkspaces(),
          throwsA(isA<HerdrException>()
              .having((e) => e.kind, 'kind', HerdrError.invalidWorkspaces)),
          reason: output,
        );
      }
    });

    test('workspaces are ordered by agent state and keep input order on ties',
        () async {
      const output = '''
{"result":{"workspaces":[
  {"workspace_id":"w1","label":"a","agent_status":"idle"},
  {"workspace_id":"w2","label":"b","agent_status":"blocked"},
  {"workspace_id":"w3","label":"c","agent_status":"idle"},
  {"workspace_id":"w4","label":"d","agent_status":"working"}
]}}''';

      final workspaces =
          await HerdrClient(_Connection({_workspaceList: output}))
              .listWorkspaces();

      expect(workspaces.map((w) => w.id), ['w2', 'w4', 'w1', 'w3']);
    });

    test('a workspace without id or label is malformed', () {
      expect(
        () => parseWorkspacesJson('{"workspaces":[{"label":"x"}]}'),
        throwsFormatException,
      );
      expect(
        () => parseWorkspacesJson('{"workspaces":["x"]}'),
        throwsFormatException,
      );
    });

    test('malformed session output is reported as an invalid list', () async {
      const command = HerdrClient.detectionCommand;
      for (final output in ['[]', '{"sessions": "x"}', '{']) {
        final client = HerdrClient(_Connection({command: output}));

        await expectLater(
          client.listRunning(),
          throwsA(isA<HerdrException>()
              .having((e) => e.kind, 'kind', HerdrError.invalidSessions)),
          reason: output,
        );
      }
    });
  });

  group('focusWorkspace', () {
    test('sends the focus command for a valid id', () async {
      final command = HerdrClient.remoteCommand('herdr workspace focus wD:1');
      final connection = _Connection({command: ''});

      await HerdrClient(connection).focusWorkspace('wD:1');

      expect(connection.commands, [command]);
    });

    test('never lets an id with shell syntax reach the server', () async {
      final connection = _Connection({});
      final client = HerdrClient(connection);

      for (final id in ['', ' w1', 'w1; rm -rf ~', r'$(id)', 'w1\nw2', '-x']) {
        await expectLater(client.focusWorkspace(id), throwsArgumentError,
            reason: id);
      }

      expect(connection.commands, isEmpty);
    });
  });

  test('an exception names its kind without extra detail', () {
    expect(HerdrException(HerdrError.notFound, cause: 'StateError').toString(),
        'HerdrException(notFound)');
  });

  test('the attach command is built from a listed session', () {
    expect(
      HerdrClient(_Connection({})).attachCommand(
        'work',
        const [HerdrSessionInfo(name: 'work', isDefault: false, running: true)],
      ),
      'herdr session attach work',
    );
  });
}
