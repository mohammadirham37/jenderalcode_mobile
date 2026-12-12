/// Compact inline diff under a file-changing tool run (fs_write, fs_edit,
/// fs_multi_edit, apply_patch), like the desktop's chat: added lines tinted
/// green with `+`, removed lines red with `−`, old/new line numbers in the
/// gutter. Long diffs show their first changed lines until expanded.
library;

import 'package:flutter/material.dart';

import '../../core/rpc/models.dart';
import '../../core/theme/app_theme.dart';
import '../project/diff.dart';
import '../project/project_widgets.dart';

/// Tools whose successful runs show what they changed.
const fileChangeTools = {'fs_write', 'fs_edit', 'fs_multi_edit', 'apply_patch'};

/// Changed lines shown before "Show all".
const collapsedChanges = 14;

/// The run's stored diff, or for older `fs_edit`/`fs_multi_edit` runs
/// without one, a diff built from the arguments (no line numbers).
List<DiffFile> toolRunDiffFiles(ToolRun run) {
  if (run.status != 'success' || !fileChangeTools.contains(run.toolName)) return const [];
  final diff = run.diff;
  if (diff != null && diff.isNotEmpty) return parseUnifiedDiff(diff);
  final path = run.args['path'];
  final edits = switch (run.toolName) {
    'fs_edit' => [run.args],
    'fs_multi_edit' => [
      for (final e in (run.args['edits'] is List ? run.args['edits'] as List : const []))
        if (e is Map) e.cast<String, dynamic>(),
    ],
    _ => const <Map<String, dynamic>>[],
  };
  final file = DiffFile(newPath: path is String ? path : '');
  for (final e in edits) {
    final oldS = e['old_string'], newS = e['new_string'];
    if (oldS is! String || newS is! String) continue;
    final h = DiffHunk('', 0, 0);
    for (final t in _splitLines(oldS)) {
      h.lines.add(DiffLine(DiffLineKind.remove, t));
      file.deletions++;
    }
    for (final t in _splitLines(newS)) {
      h.lines.add(DiffLine(DiffLineKind.add, t));
      file.additions++;
    }
    file.hunks.add(h);
  }
  return file.hunks.isEmpty ? const [] : [file];
}

List<String> _splitLines(String s) {
  if (s.isEmpty) return const [];
  final lines = s.split('\n');
  if (lines.last.isEmpty) lines.removeLast();
  return [for (final l in lines) l.endsWith('\r') ? l.substring(0, l.length - 1) : l];
}

/// Text after the second `@@` (git's function context).
String _hunkContext(String header) {
  final m = RegExp(r'^@@[^@]*@@\s?(.*)$').firstMatch(header);
  return m?.group(1) ?? '';
}

enum _RowKind { file, sep, line }

class _Row {
  const _Row.file(this.file) : kind = _RowKind.file, text = '', line = null;
  const _Row.sep(this.text) : kind = _RowKind.sep, file = null, line = null;
  const _Row.line(DiffLine this.line) : kind = _RowKind.line, file = null, text = '';
  final _RowKind kind;
  final DiffFile? file;
  final String text;
  final DiffLine? line;

  bool get changed => line != null && (line!.kind == DiffLineKind.add || line!.kind == DiffLineKind.remove);
}

/// Green and red that read well on both themes.
({Color add, Color del}) diffColors(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark
      ? (add: const Color(0xFF34D399), del: const Color(0xFFF87171))
      : (add: const Color(0xFF047857), del: const Color(0xFFB91C1C));
}

class InlineDiff extends StatefulWidget {
  const InlineDiff({super.key, required this.run});
  final ToolRun run;

  @override
  State<InlineDiff> createState() => _InlineDiffState();
}

class _InlineDiffState extends State<InlineDiff> {
  bool _all = false;
  // Parsing is cached per run state; chats hold many cards.
  Object? _cacheKey;
  List<DiffFile> _files = const [];
  List<_Row> _rows = const [];

  void _parse() {
    final r = widget.run;
    final key = (r.id, r.status, r.diff, identityHashCode(r.args));
    if (key == _cacheKey) return;
    _cacheKey = key;
    _files = toolRunDiffFiles(r);
    _rows = [
      for (final f in _files) ...[
        _Row.file(f),
        for (var i = 0; i < f.hunks.length; i++) ...[
          if (i > 0) _Row.sep(_hunkContext(f.hunks[i].header)),
          for (final l in f.hunks[i].lines) _Row.line(l),
        ],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    _parse();
    if (_files.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final rows = _rows;

    var cut = rows.length;
    var changed = 0;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].changed && ++changed >= collapsedChanges) {
        cut = i + 1;
        break;
      }
    }
    final hidden = rows.skip(cut).any((r) => r.kind == _RowKind.line);
    final shown = _all || !hidden ? rows : rows.sublist(0, cut);
    final lineCount = rows.where((r) => r.kind == _RowKind.line).length;

    final sections = <(DiffFile, List<_Row>)>[];
    for (final r in shown) {
      if (r.kind == _RowKind.file) {
        sections.add((r.file!, <_Row>[]));
      } else if (sections.isNotEmpty) {
        sections.last.$2.add(r);
      }
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < sections.length; i++) ...[
          _FileHeader(
            file: sections[i].$1,
            onOpen: i == 0 && (widget.run.diff ?? '').isNotEmpty
                ? () => DiffScreen.push(
                    context,
                    title: _files.length == 1 ? _files.first.path : 'Patch',
                    load: () async => _files,
                  )
                : null,
          ),
          if (sections[i].$2.isNotEmpty) _DiffLines(rows: sections[i].$2),
        ],
      ],
    );

    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_all && hidden)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 460),
              child: SingleChildScrollView(child: body),
            )
          else
            body,
          if (hidden)
            InkWell(
              onTap: () => setState(() => _all = !_all),
              child: Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: cs.outlineVariant)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Row(
                  children: [
                    Icon(_all ? Icons.expand_less : Icons.expand_more, size: 16, color: cs.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(
                      _all ? 'Show less' : 'Show all ($lineCount lines)',
                      style: mono(context, size: 11.5, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FileHeader extends StatelessWidget {
  const _FileHeader({required this.file, this.onOpen});
  final DiffFile file;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = diffColors(context);
    final tag = file.isNew
        ? 'new'
        : file.isDeleted
        ? 'deleted'
        : file.isRename
        ? 'renamed'
        : file.isBinary
        ? 'binary'
        : null;
    return Container(
      color: cs.surfaceContainer,
      padding: EdgeInsets.fromLTRB(10, onOpen == null ? 6 : 0, onOpen == null ? 10 : 0, onOpen == null ? 6 : 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              file.path.isEmpty ? '(file)' : file.path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono(context, size: 11.5, color: cs.onSurface),
            ),
          ),
          if (tag != null) ...[
            const SizedBox(width: 6),
            Text(tag, style: mono(context, size: 10.5, color: cs.onSurfaceVariant)),
          ],
          const SizedBox(width: 8),
          Text('+${file.additions}', style: mono(context, size: 11.5, color: c.add)),
          const SizedBox(width: 6),
          Text('−${file.deletions}', style: mono(context, size: 11.5, color: c.del)),
          if (onOpen != null)
            IconButton(
              tooltip: 'Open diff',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              icon: Icon(Icons.open_in_full, color: cs.onSurfaceVariant),
              onPressed: onOpen,
            ),
        ],
      ),
    );
  }
}

/// The lines of one file: they keep their width and scroll sideways.
class _DiffLines extends StatelessWidget {
  const _DiffLines({required this.rows});
  final List<_Row> rows;

  static const _fontSize = 11.5;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = diffColors(context);
    final style = mono(context, size: _fontSize, color: cs.onSurface);
    final tp = TextPainter(
      text: TextSpan(text: 'mmmmmmmmmm', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final charW = tp.width / 10;
    tp.dispose();

    var maxLen = 0;
    var maxNo = 0;
    for (final r in rows) {
      final l = r.line;
      final len = l?.text.length ?? r.text.length;
      if (len > maxLen) maxLen = len;
      if (l != null) {
        if ((l.oldNo ?? 0) > maxNo) maxNo = l.oldNo!;
        if ((l.newNo ?? 0) > maxNo) maxNo = l.newNo!;
      }
    }
    const markW = 16.0;
    final addBg = c.add.withValues(alpha: 0.13);
    final delBg = c.del.withValues(alpha: 0.13);

    return LayoutBuilder(
      builder: (context, box) {
        // Line numbers only when both gutters fit in a quarter of the width.
        final fullNoW = ('$maxNo'.length + 1) * charW;
        final numbered = maxNo > 0 && (!box.maxWidth.isFinite || fullNoW * 2 <= box.maxWidth / 4);
        final noW = numbered ? fullNoW : 0.0;
        final width = (noW * 2 + markW + maxLen.clamp(0, 2000) * charW + 16).clamp(box.maxWidth, double.infinity);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in rows)
                  if (r.kind == _RowKind.sep)
                    Container(
                      color: cs.surfaceContainerHigh.withValues(alpha: 0.6),
                      padding: EdgeInsets.only(left: noW * 2 + 4),
                      child: Text(
                        r.text.isEmpty ? '⋯' : '⋯ ${r.text}',
                        maxLines: 1,
                        softWrap: false,
                        style: mono(context, size: 10.5, color: cs.onSurfaceVariant),
                      ),
                    )
                  else
                    _line(context, r.line!, numbered, noW, markW, addBg, delBg, c),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _line(
    BuildContext context,
    DiffLine l,
    bool numbered,
    double noW,
    double markW,
    Color addBg,
    Color delBg,
    ({Color add, Color del}) c,
  ) {
    final cs = Theme.of(context).colorScheme;
    if (l.kind == DiffLineKind.meta) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(
          l.text.replaceFirst(RegExp(r'^\\\s?'), ''),
          softWrap: false,
          style: mono(context, size: 10.5, color: cs.onSurfaceVariant).copyWith(fontStyle: FontStyle.italic),
        ),
      );
    }
    final add = l.kind == DiffLineKind.add;
    final del = l.kind == DiffLineKind.remove;
    final noStyle = mono(context, size: 10.5, color: cs.onSurfaceVariant.withValues(alpha: 0.75));
    String no(int? n) => n == null ? '' : '$n';
    return Container(
      color: add ? addBg : (del ? delBg : null),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (numbered) ...[
            SizedBox(
              width: noW,
              child: Text(no(l.oldNo), textAlign: TextAlign.right, style: noStyle),
            ),
            SizedBox(
              width: noW,
              child: Text(no(l.newNo), textAlign: TextAlign.right, style: noStyle),
            ),
          ],
          SizedBox(
            width: markW,
            child: Text(
              add ? '+' : (del ? '−' : ''),
              textAlign: TextAlign.center,
              style: mono(context, size: _fontSize, color: add ? c.add : c.del, weight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Text(
              l.text,
              softWrap: false,
              style: mono(context, size: _fontSize, color: cs.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}
