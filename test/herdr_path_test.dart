import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';

void main() {
  test('runs a herdr installed only in ~/.local/bin', () async {
    final home = await Directory.systemTemp.createTemp('littup-home');
    addTearDown(() => home.delete(recursive: true));
    final binary = File('${home.path}/.local/bin/herdr');
    await binary.create(recursive: true);
    await binary.writeAsString('#!/bin/sh\necho "ran \$*"\n');
    await Process.run('chmod', ['+x', binary.path]);

    final result = await Process.run(
      '/bin/sh',
      ['-c', HerdrClient.remoteCommand('herdr session attach work')],
      environment: {'HOME': home.path, 'PATH': '/usr/bin:/bin'},
      includeParentEnvironment: false,
    );

    expect(result.stdout, 'ran session attach work\n');
  });
}
