import 'package:flutter_test/flutter_test.dart';
import 'package:jenderalcode_mobile/core/rpc/models.dart';
import 'package:jenderalcode_mobile/features/sessions/project_search.dart';

Workspace ws(String name, String path) =>
    Workspace(id: name, name: name, rootPath: path, lastOpenedAt: 0, isGitRepo: false);

void main() {
  final all = [
    ws('lms-sma-banyumas', '/Users/a/Herd/lms-sma-banyumas'),
    ws('pos-livewire4', '/Users/a/Herd/pos-livewire4'),
    ws('sma-banyumas', '/Users/a/Herd/sma-banyumas'),
    ws('ribut-payroll', '/Users/a/Documents/go_project/payroll'),
  ];
  List<String> names(String q) => [for (final w in filterWorkspaces(all, q)) w.name];

  test('empty query keeps every project in order', () {
    expect(names(''), names('   '));
    expect(names('').length, 4);
  });

  test('matches name or path, case-insensitive, prefix names first', () {
    expect(names('SMA'), ['sma-banyumas', 'lms-sma-banyumas']);
    expect(names('go_project'), ['ribut-payroll']);
    expect(names('zzz'), isEmpty);
  });

  test('every word must match', () {
    expect(names('herd pos'), ['pos-livewire4']);
    expect(names('banyumas lms'), ['lms-sma-banyumas']);
  });
}
