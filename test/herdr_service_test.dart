import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';

void main() {
  test('parseSessionsJson with default+named', () {
    const raw = '''
{"sessions":[
  {"name":"default","default":true,"running":true},
  {"name":"work","default":false,"running":true,"session_dir":"/tmp/h","socket_path":"/tmp/h/sock"}
]}''';
    final sessions = parseSessionsJson(raw);
    expect(sessions.length, 2);
    expect(sessions[0].running, isTrue);
    expect(sessions[1].sessionDir, '/tmp/h');
  });

  test('runningSessions filters stopped default', () {
    const raw = '''
{"sessions":[
  {"name":"default","default":true,"running":false},
  {"name":"work","default":false,"running":true}
]}''';
    final running = runningSessions(raw);
    expect(running.length, 1);
    expect(running.first.name, 'work');
  });

  test('buildAttachCommand allowlist', () {
    const allowed = [HerdrSessionInfo(name: 'work', isDefault: false, running: true)];
    expect(HerdrClient.buildAttachCommand('work', allowed), 'herdr session attach work');
    expect(HerdrClient.buildAttachCommand(null, allowed), 'herdr');
    expect(() => HerdrClient.buildAttachCommand('evil; rm -rf ~', allowed), throwsArgumentError);
  });

  test('prefix bytes', () {
    expect(const HerdrPrefix().firstPrefixBytes, [0x02]);
  });
}
