import 'package:flutter_test/flutter_test.dart';
import 'package:jenderalcode_mobile/features/desktops/activity.dart';

void main() {
  test('parses the desktop activity list and skips malformed entries', () {
    final list = AgentActivity.listFrom([
      {'workspace_id': 'w1', 'kind': 'chat', 'id': 's1', 'title': 'Fix login'},
      {'workspace_id': 'w1', 'kind': 'agent', 'id': 't1', 'title': 'Claude Code'},
      {'workspace_id': 'w2', 'id': 't2'},
      {'kind': 'chat', 'id': 'broken'},
      'nonsense',
    ]);
    expect(list.map((a) => a.id), ['s1', 't1', 't2']);
    expect(list[0].label, 'Chat: Fix login');
    expect(list[1].label, 'Claude Code');
    expect(list[2].kind, 'agent');
    expect(list[2].label, 'Agent');
  });

  test('anything but a list means nothing is working', () {
    expect(AgentActivity.listFrom(null), isEmpty);
    expect(AgentActivity.listFrom({'activity': []}), isEmpty);
  });
}
