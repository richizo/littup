import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';

const _fixture = '''
{"id":"cli:workspace:list","result":{"type":"workspace_list","workspaces":[
{"active_tab_id":"wF:t1","agent_status":"idle","focused":false,"label":"planisa-workflow-sdd","number":1,"pane_count":1,"tab_count":1,"workspace_id":"wF"},
{"active_tab_id":"wD:t1","agent_status":"working","focused":true,"label":"littup","number":5,"pane_count":1,"tab_count":1,"workspace_id":"wD"},
{"active_tab_id":"wB:t1","agent_status":"blocked","focused":false,"label":"fractal","number":3,"pane_count":2,"tab_count":2,"workspace_id":"wB"}
]}}''';

void main() {
  test('parseWorkspacesJson sorts blocked first', () {
    final workspaces = parseWorkspacesJson(_fixture);
    expect(workspaces.length, 3);
    expect(workspaces.first.state, HerdrAgentState.blocked);
    expect(workspaces.first.name, 'fractal');
    expect(workspaces[1].state, HerdrAgentState.working);
    expect(workspaces[2].state, HerdrAgentState.done);
    expect(workspaces[2].tabCount, 1);
  });

  test('parseWorkspacesJson preserves input order within equal states', () {
    final items = [
      for (var i = 39; i >= 0; i--)
        {
          'workspace_id': 'w$i',
          'label': 'Workspace $i',
          'agent_status': i.isEven ? 'blocked' : 'working',
        },
    ];
    final workspaces = parseWorkspacesJson(jsonEncode({'workspaces': items}));

    expect(workspaces.map((workspace) => workspace.id), [
      for (var i = 38; i >= 0; i -= 2) 'w$i',
      for (var i = 39; i >= 1; i -= 2) 'w$i',
    ]);
  });

  test('agentStateFromHerdr mapping', () {
    expect(agentStateFromHerdr('blocked'), HerdrAgentState.blocked);
    expect(agentStateFromHerdr('working'), HerdrAgentState.working);
    expect(agentStateFromHerdr('idle'), HerdrAgentState.done);
    expect(agentStateFromHerdr('weird'), HerdrAgentState.unknown);
    expect(agentStateFromHerdr(null), HerdrAgentState.unknown);
  });

  test('parseWorkspacesJson rejects non-object payload', () {
    expect(() => parseWorkspacesJson('[]'), throwsFormatException);
  });
}
