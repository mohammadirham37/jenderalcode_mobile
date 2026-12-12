import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jenderalcode_mobile/core/rpc/models.dart';
import 'package:jenderalcode_mobile/core/theme/app_theme.dart';
import 'package:jenderalcode_mobile/features/chat/chat_widgets.dart';
import 'package:jenderalcode_mobile/features/chat/inline_diff.dart';
import 'package:jenderalcode_mobile/features/project/diff.dart';

ToolRun run(String tool, Map<String, dynamic> args, {String? diff, String status = 'success'}) => ToolRun.fromJson({
  'id': 'r-$tool',
  'session_id': 's',
  'tool_name': tool,
  'status': status,
  'args': args,
  'created_at': 1,
  'diff': ?diff,
});

// What the desktop stores for an fs_edit (protocol §6.4).
const editDiff = '''diff --git a/src/app.ts b/src/app.ts
--- a/src/app.ts
+++ b/src/app.ts
@@ -1,3 +1,3 @@
 import x from "x";
-const a = 1;
+const a = 2;
 export default a;
''';

// apply_patch: an added, a moved and a deleted file, cut at the cap.
const patchDiff = '''diff --git a/new.rs b/new.rs
new file mode 100644
--- a/new.rs
+++ b/new.rs
@@ -0,0 +1,1 @@
+pub fn n() {}
diff --git a/mv.txt b/moved/mv.txt
rename from mv.txt
rename to moved/mv.txt
--- a/moved/mv.txt
+++ b/moved/mv.txt
@@ -1,2 +1,2 @@
 keep
-me
+you
diff --git a/old.txt b/old.txt
deleted file mode 100644
--- a/old.txt
+++ b/old.txt
@@ -1,1 +0,0 @@
-bye
\\ diff truncated: 12 more line(s) not shown
''';

String bigDiff(int n) {
  final b = StringBuffer('diff --git a/big.txt b/big.txt\n--- a/big.txt\n+++ b/big.txt\n@@ -0,0 +1,$n @@\n');
  for (var i = 1; i <= n; i++) {
    b.writeln('+line $i');
  }
  return b.toString();
}

Future<void> pump(WidgetTester t, Widget child, {bool dark = false}) => t.pumpWidget(
  MaterialApp(
    theme: buildTheme(dark ? Brightness.dark : Brightness.light),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  test('parses the stored diff of a run', () {
    final r = run('fs_edit', {'path': 'src/app.ts'}, diff: editDiff);
    expect(r.diff, editDiff);
    final files = toolRunDiffFiles(r);
    expect(files.single.path, 'src/app.ts');
    expect((files.single.additions, files.single.deletions), (1, 1));
    final lines = files.single.hunks.single.lines;
    expect(lines[1].kind, DiffLineKind.remove);
    expect(lines[1].oldNo, 2);
    expect(lines[2].newNo, 2);
  });

  test('apply_patch: one section per file, flags and the truncation line', () {
    final files = toolRunDiffFiles(run('apply_patch', {'patch': '…'}, diff: patchDiff));
    expect(files.map((f) => f.path), ['new.rs', 'moved/mv.txt', 'old.txt']);
    expect(files[0].isNew, isTrue);
    expect(files[1].isRename, isTrue);
    expect(files[2].isDeleted, isTrue);
    expect(files[2].hunks.single.lines.last.kind, DiffLineKind.meta);
  });

  test('older fs_edit / fs_multi_edit runs fall back to their arguments', () {
    final e = toolRunDiffFiles(run('fs_edit', {'path': 'a.txt', 'old_string': 'x\ny\n', 'new_string': 'z'}));
    expect(e.single.path, 'a.txt');
    expect(e.single.hunks.single.lines.map((l) => (l.kind, l.text, l.oldNo)), [
      (DiffLineKind.remove, 'x', null),
      (DiffLineKind.remove, 'y', null),
      (DiffLineKind.add, 'z', null),
    ]);
    final m = toolRunDiffFiles(
      run('fs_multi_edit', {
        'path': 'a.txt',
        'edits': [
          {'old_string': 'a', 'new_string': 'b'},
          {'old_string': 'c', 'new_string': 'd'},
          'junk',
        ],
      }),
    );
    expect(m.single.hunks.length, 2);
    expect((m.single.additions, m.single.deletions), (2, 2));
  });

  test('no diff for failed runs, other tools, or fs_write without one', () {
    expect(toolRunDiffFiles(run('fs_edit', {'old_string': 'a', 'new_string': 'b'}, status: 'error')), isEmpty);
    expect(toolRunDiffFiles(run('fs_read', {'path': 'a'}, diff: editDiff)), isEmpty);
    expect(toolRunDiffFiles(run('fs_write', {'path': 'a', 'content': 'x'})), isEmpty);
  });

  for (final dark in [false, true]) {
    testWidgets('tool run card shows the diff inline (dark: $dark)', (t) async {
      t.view.physicalSize = const Size(360 * 3, 640 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await pump(
        t,
        ToolRunCard(
          run: run('fs_edit', {'path': 'src/app.ts'}, diff: editDiff),
          onDecide: (a, b) {},
        ),
        dark: dark,
      );
      expect(find.descendant(of: find.byType(InlineDiff), matching: find.text('src/app.ts')), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('−1'), findsOneWidget);
      expect(find.text('const a = 1;'), findsOneWidget);
      expect(find.text('const a = 2;'), findsOneWidget);
      expect(find.text('+'), findsOneWidget);
      expect(find.text('−'), findsOneWidget);
      expect(find.textContaining('Show all'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('long diffs collapse until "Show all"', (t) async {
    await pump(t, InlineDiff(run: run('fs_write', {'path': 'big.txt'}, diff: bigDiff(40))));
    expect(find.text('line 14'), findsOneWidget);
    expect(find.text('line 15'), findsNothing);
    expect(find.text('Show all (40 lines)'), findsOneWidget);
    await t.tap(find.text('Show all (40 lines)'));
    await t.pump();
    expect(find.text('Show less'), findsOneWidget);
    await t.scrollUntilVisible(find.text('line 40'), 200, scrollable: find.byType(Scrollable).at(1));
    expect(find.text('line 40'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('failed runs show no diff', (t) async {
    await pump(
      t,
      ToolRunCard(
        run: run('fs_edit', {'path': 'a'}, diff: editDiff, status: 'error'),
        onDecide: (a, b) {},
      ),
    );
    expect(find.byType(InlineDiff), findsNothing);
  });
}
