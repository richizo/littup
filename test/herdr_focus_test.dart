import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/ssh/ssh_connection.dart';

class _Connection implements SshConnection {
  final commands = <String>[];

  @override
  Future<String> execute(String command) async {
    commands.add(command);
    return '';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('focusWorkspace focuses the given id', () async {
    final connection = _Connection();

    await HerdrClient(connection).focusWorkspace('wM');

    expect(connection.commands,
        [HerdrClient.remoteCommand('herdr workspace focus wM')]);
  });

  test('focusWorkspace never sends an unsafe id', () async {
    final connection = _Connection();

    for (final id in ["w'; rm -rf ~; '", r'$(id)', '--help', '', 'a b']) {
      await expectLater(
          HerdrClient(connection).focusWorkspace(id), throwsArgumentError);
    }
    expect(connection.commands, isEmpty);
  });
}
