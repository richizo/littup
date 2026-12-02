import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';

const _seed = 0x1177;
const _mutations = 400;

const _session = {'name': 'work-01', 'default': false, 'running': true};
const _workspace = {
  'workspace_id': 'w1',
  'label': 'Review',
  'agent_status': 'blocked',
  'tab_count': 1,
};
const _fieldValues = <Object?>[
  null,
  true,
  false,
  '',
  'unexpected',
  -1,
  1,
  1.5,
  [],
  {},
];

Iterable<String> _mutate(List<String> corpus) sync* {
  yield* corpus;
  final random = Random(_seed);
  for (var sample = 0; sample < _mutations; sample++) {
    final units = corpus[random.nextInt(corpus.length)].codeUnits.toList();
    final edits = 1 + random.nextInt(4);
    for (var edit = 0; edit < edits; edit++) {
      final offset = random.nextInt(units.length + 1);
      if (offset < units.length && random.nextBool()) {
        units.removeAt(offset);
      } else {
        units.insert(offset, random.nextInt(128));
      }
    }
    yield String.fromCharCodes(units);
  }
}

String _case(String input) => 'seed $_seed, input ${jsonEncode(input)}';

void main() {
  test('mutated session responses parse or fail with FormatException', () {
    final corpus = [
      jsonEncode({
        'sessions': [
          _session,
          {..._session, 'name': 'stopped', 'running': false},
        ],
      }),
      for (final field in [
        'name',
        'default',
        'running',
        'session_dir',
        'socket_path',
      ])
        for (final value in _fieldValues)
          jsonEncode({
            'sessions': [
              {..._session, field: value},
            ],
          }),
      '{"sessions": [',
    ];

    var accepted = 0;
    var rejected = 0;
    for (final input in _mutate(corpus)) {
      try {
        final sessions = parseSessionsJson(input);
        expect(
          sessions.every((session) => session.name.isNotEmpty),
          isTrue,
          reason: _case(input),
        );
        expect(
          runningSessions(input).map((session) => session.name),
          sessions
              .where((session) => session.running)
              .map((session) => session.name),
          reason: _case(input),
        );
        accepted++;
      } on FormatException {
        rejected++;
      } on TypeError catch (error) {
        fail('${_case(input)} produced $error instead of a FormatException');
      }
    }

    expect(accepted, greaterThan(0));
    expect(rejected, greaterThan(0));
  });

  test('mutated workspace responses parse or fail with FormatException', () {
    final corpus = [
      jsonEncode({
        'result': {
          'workspaces': [
            {..._workspace, 'workspace_id': 'w2', 'agent_status': 'working'},
            _workspace,
          ],
        },
      }),
      for (final field in _workspace.keys)
        for (final value in _fieldValues)
          jsonEncode({
            'workspaces': [
              {..._workspace, field: value},
            ],
          }),
      '{"workspaces":[{"workspace_id":"w1","label":"Review","tab_count":1e999}]}',
      '{"workspaces": [',
    ];

    var accepted = 0;
    var rejected = 0;
    for (final input in _mutate(corpus)) {
      try {
        final states = parseWorkspacesJson(input)
            .map((workspace) => workspace.state.index)
            .toList();
        expect(states, [...states]..sort(), reason: _case(input));
        accepted++;
      } on FormatException {
        rejected++;
      } on UnsupportedError catch (error) {
        fail('${_case(input)} produced $error instead of a FormatException');
      }
    }

    expect(accepted, greaterThan(0));
    expect(rejected, greaterThan(0));
  });

  test('mutated deep links resolve only to allowed commands', () {
    const defaultLink = 'littup://herdr?workspace=w1';
    const namedLink = '$defaultLink&session=work-01';
    const duplicateLinks = [
      '$namedLink&%73ession=work-01',
      '$namedLink&workspace=w2',
    ];
    const allowed = [
      HerdrSessionInfo(name: 'work-01', isDefault: false, running: true),
    ];
    const commands = ['herdr', 'herdr session attach work-01'];

    for (final input in duplicateLinks) {
      expect(
        () => deepLinkToCommand(Uri.parse(input), allowed),
        throwsFormatException,
        reason: _case(input),
      );
    }

    var accepted = 0;
    var rejected = 0;
    for (final input in _mutate([
      defaultLink,
      namedLink,
      ...duplicateLinks,
      '$defaultLink&session=unknown',
      'littup://unexpected?session=work-01',
      'littup://herdr?workspace=%FF',
      'littup://herdr?workspace=',
    ])) {
      try {
        final command = deepLinkToCommand(Uri.parse(input), allowed);
        expect(commands, contains(command), reason: _case(input));
        accepted++;
      } on FormatException {
        rejected++;
      } on ArgumentError {
        rejected++;
      }
    }

    expect(accepted, greaterThan(0));
    expect(rejected, greaterThan(0));
  });
}
