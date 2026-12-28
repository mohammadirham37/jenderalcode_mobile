import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../agents/agent_cli.dart';
import 'extra_keys.dart';
import 'terminal_controller.dart';
import 'terminal_look.dart';
import 'terminal_state.dart';

class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({
    super.key,
    required this.desktopId,
    required this.terminalId,
    this.initialTitle,
  });
  final String desktopId;
  final String terminalId;
  final String? initialTitle;

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  late final AppLifecycleListener _lifecycle;
  final _focus = FocusNode();
  final _hScroll = ScrollController();
  final _sel = TerminalController();
  final _draft = TextEditingController();
  final _draftFocus = FocusNode();

  /// Compose box open? Null until chosen: open for agent tabs, where typing
  /// key by key over the network lags.
  bool? _compose;
  double _fontSize = defaultTerminalFontSize;

  // Pinch zoom, tracked from raw pointers so scrolling keeps working.
  final _pointers = <int, Offset>{};
  double? _pinchStartDistance;
  double _pinchStartFont = defaultTerminalFontSize;

  // One-finger vertical drags over a full-screen program. xterm.dart's own
  // handler never gets them on touch (its inner Scrollable wins the gesture
  // arena), so they are turned into scroll input here.
  int? _dragPointer;
  double _dragCarry = 0;

  TermKey get _key => (desktopId: widget.desktopId, terminalId: widget.terminalId);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(terminalSessionProvider(_key).notifier).reattach(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _focus.dispose();
    _hScroll.dispose();
    _draft.dispose();
    _draftFocus.dispose();
    _sel.dispose();
    super.dispose();
  }

  void _zoom(double size) {
    final s = size.clamp(minTerminalFontSize, maxTerminalFontSize).toDouble();
    if ((s - _fontSize).abs() < 0.25) return;
    setState(() => _fontSize = s);
  }

  double? _distance() {
    if (_pointers.length < 2) return null;
    final p = _pointers.values.take(2).toList();
    return (p[0] - p[1]).distance;
  }

  void _onPointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    _dragPointer = _pointers.length == 1 ? e.pointer : null;
    _dragCarry = 0;
    if (_pointers.length == 2) {
      _pinchStartDistance = _distance();
      _pinchStartFont = _fontSize;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    if (e.pointer == _dragPointer && _pointers.length == 1) _dragScroll(e.delta.dy);
    final start = _pinchStartDistance;
    final now = _distance();
    if (start != null && now != null && start > 20) _zoom(_pinchStartFont * now / start);
  }

  void _dragScroll(double dy) {
    final ctl = ref.read(terminalSessionProvider(_key).notifier);
    if (!ctl.emulator.isUsingAltBuffer) return;
    final line = measureCell(terminalStyle(_fontSize)).height;
    _dragCarry += dy;
    final lines = (_dragCarry / line).truncate();
    if (lines == 0) return;
    _dragCarry -= lines * line;
    // Finger down = content down = scroll up.
    ctl.scrollProgram(-lines);
  }

  void _onPointerUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (e.pointer == _dragPointer) _dragPointer = null;
    if (_pointers.length < 2) _pinchStartDistance = null;
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    ref.read(terminalSessionProvider(_key).notifier).paste(text);
  }

  Future<void> _copySelection() async {
    final range = _sel.selection;
    if (range == null) return;
    final ctl = ref.read(terminalSessionProvider(_key).notifier);
    final text = terminalCopyText(ctl.emulator.buffer.getText(range));
    _sel.clearSelection();
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)));
  }

  void _openText() {
    final ctl = ref.read(terminalSessionProvider(_key).notifier);
    final text = terminalCopyText(ctl.emulator.buffer.getText());
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _TerminalTextScreen(text: text)));
  }

  void _send() {
    final text = _draft.text;
    _draft.clear();
    ref.read(terminalSessionProvider(_key).notifier).submit(text);
  }

  void _toggleCompose(bool open) {
    setState(() => _compose = !open);
    if (!open) {
      _draftFocus.requestFocus();
    } else {
      _focus.requestFocus();
    }
  }

  Future<void> _close() async {
    final ok = await confirmDialog(
      context,
      title: 'Close terminal?',
      body: 'This ends the shell and every process running in it.',
      confirm: 'Close',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final closed = await ref.read(terminalSessionProvider(_key).notifier).close();
    if (closed && mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = ref.watch(terminalSessionProvider(_key));
    final ctl = ref.read(terminalSessionProvider(_key).notifier);
    final info = s.info;
    final remote = info?.isRemote ?? false;
    final bypass = (info?.bypass ?? false) || ref.watch(bypassTerminalsProvider).contains(widget.terminalId);
    final compose = _compose ?? (info?.isAgent ?? false);
    final title = (info?.title.isNotEmpty ?? false) ? info!.title : (widget.initialTitle ?? 'Terminal');
    final meta = [
      if (info != null) info.isAgent ? 'agent' : 'shell',
      if (info != null) remote ? 'phone' : 'desktop tab',
      '${s.cols}×${s.rows}',
      if (s.attaching) 'attaching…',
    ].join(' · ');

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (bypass) ...[
              Icon(Icons.remove_moderator_outlined, size: 16, color: cs.error),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
            ),
          ]),
          const SizedBox(height: 2),
          Text(meta, style: mono(context, size: 11, color: cs.onSurfaceVariant)),
        ]),
        actions: [
          ListenableBuilder(
            listenable: _sel,
            builder: (_, _) => _sel.selection == null
                ? IconButton(
                    tooltip: 'Select text to copy',
                    icon: const Icon(Icons.select_all, size: 20),
                    onPressed: _openText,
                  )
                : IconButton(
                    tooltip: 'Copy selection',
                    icon: Icon(Icons.copy, size: 20, color: cs.primary),
                    onPressed: _copySelection,
                  ),
          ),
          IconButton(
            tooltip: 'Smaller text',
            icon: const Icon(Icons.text_decrease, size: 20),
            onPressed: () => _zoom(_fontSize - 1),
          ),
          IconButton(
            tooltip: 'Larger text',
            icon: const Icon(Icons.text_increase, size: 20),
            onPressed: () => _zoom(_fontSize + 1),
          ),
          if (remote)
            IconButton(
              tooltip: 'Close terminal',
              icon: Icon(Icons.close, color: cs.error),
              onPressed: _close,
            ),
        ],
        bottom: s.attaching
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: Column(children: [
        const ConnectionStrip(),
        if (s.exited)
          _Strip(
            text: s.exitCode == null ? processExitedText : '$processExitedText · code ${s.exitCode}',
            color: cs.onSurfaceVariant,
          ),
        if (s.error != null) _Strip(text: s.error!, color: cs.error, onClose: ctl.clearError),
        Expanded(
          child: Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerUp,
            child: _terminal(context, s, ctl, remote, compose),
          ),
        ),
        if (compose) _ComposeBar(controller: _draft, focusNode: _draftFocus, enabled: !s.exited, onSend: _send),
        _ExtraKeyBar(
          ctrlArmed: s.ctrlArmed,
          enabled: !s.exited,
          compose: compose,
          onKey: (k) {
            ctl.pressKey(k);
            if (!compose && !_focus.hasFocus) _focus.requestFocus();
          },
          onPaste: _paste,
          onCompose: () => _toggleCompose(compose),
        ),
      ]),
    );
  }

  Widget _terminal(BuildContext context, TermState s, TerminalSessionController ctl, bool remote, bool compose) {
    final theme = terminalThemeFor(Theme.of(context).brightness);
    final style = terminalStyle(_fontSize);
    Widget view({required bool autoResize}) => TerminalView(
          ctl.emulator,
          key: ValueKey(s.generation),
          controller: _sel,
          focusNode: _focus,
          autofocus: !compose,
          autoResize: autoResize,
          theme: theme,
          textStyle: style,
          textScaler: TextScaler.noScaling,
          padding: const EdgeInsets.all(terminalPadding),
          readOnly: s.exited,
          keyboardAppearance: Theme.of(context).brightness,
          deleteDetection: true,
        );
    if (remote || s.info == null) {
      return ColoredBox(color: theme.background, child: view(autoResize: true));
    }
    // Desktop tab: render at the desktop's grid and scroll sideways; never
    // resize it from here.
    final cell = measureCell(style);
    final width = s.cols * cell.width + terminalPadding * 2 + 1;
    return ColoredBox(
      color: theme.background,
      child: LayoutBuilder(
        builder: (_, c) => Scrollbar(
          controller: _hScroll,
          child: SingleChildScrollView(
            controller: _hScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width < c.maxWidth ? c.maxWidth : width,
              height: c.maxHeight,
              child: view(autoResize: false),
            ),
          ),
        ),
      ),
    );
  }
}

/// Everything in the terminal (scrollback and screen) as plain text, so the
/// phone's own selection handles, Copy and Select all work on it.
class _TerminalTextScreen extends StatelessWidget {
  const _TerminalTextScreen({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Select text'),
        actions: [
          IconButton(
            tooltip: 'Copy all',
            icon: const Icon(Icons.copy_all),
            onPressed: text.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)));
                  },
          ),
        ],
      ),
      body: text.isEmpty
          ? Center(child: Text('Nothing to copy yet.', style: TextStyle(color: cs.onSurfaceVariant)))
          : SingleChildScrollView(
              reverse: true,
              padding: const EdgeInsets.all(12),
              child: SelectableText(text, style: mono(context, size: 12.5)),
            ),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.text, required this.color, this.onClose});
  final String text;
  final Color color;
  final VoidCallback? onClose;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(14, 6, onClose == null ? 14 : 4, 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.4))),
        ),
        child: Row(children: [
          Expanded(child: Text(text, style: mono(context, size: 11.5, color: color))),
          if (onClose != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close, size: 16, color: color),
              onPressed: onClose,
            ),
        ]),
      );
}

/// Write a whole prompt on the phone, then send it in one go (paste +
/// Enter), so network lag never shows while typing.
class _ComposeBar extends StatelessWidget {
  const _ComposeBar({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onSend,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            enabled: enabled,
            minLines: 1,
            maxLines: 5,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontSize: 14),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Write a prompt, then send',
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              border: OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, v, _) => IconButton(
            tooltip: v.text.isEmpty ? 'Send Enter' : 'Send',
            onPressed: enabled ? onSend : null,
            icon: Icon(v.text.isEmpty ? Icons.keyboard_return : Icons.send, color: enabled ? cs.primary : null),
          ),
        ),
      ]),
    );
  }
}

/// Esc, Tab, sticky Ctrl, ^C, arrows and a few symbols, above the keyboard.
class _ExtraKeyBar extends StatelessWidget {
  const _ExtraKeyBar({
    required this.ctrlArmed,
    required this.enabled,
    required this.compose,
    required this.onKey,
    required this.onPaste,
    required this.onCompose,
  });
  final bool ctrlArmed;
  final bool enabled;
  final bool compose;
  final ValueChanged<ExtraKey> onKey;
  final VoidCallback onPaste;
  final VoidCallback onCompose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget key(String label, VoidCallback? onTap, {bool active = false, String? tip}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Material(
            color: active ? cs.primary : cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(radius),
            child: InkWell(
              borderRadius: BorderRadius.circular(radius),
              canRequestFocus: false,
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minWidth: 40),
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                child: Text(label,
                    semanticsLabel: tip,
                    style: mono(context,
                        size: 13,
                        weight: FontWeight.w600,
                        color: active ? cs.onPrimary : (onTap == null ? cs.outline : cs.onSurface))),
              ),
            ),
          ),
        );
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surface,
          border: Border(top: BorderSide(color: cs.outlineVariant)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: IconButton(
                tooltip: compose ? 'Type straight into the terminal' : 'Compose a prompt',
                visualDensity: VisualDensity.compact,
                isSelected: compose,
                onPressed: enabled ? onCompose : null,
                icon: const Icon(Icons.edit_note, size: 22),
                selectedIcon: Icon(Icons.edit_note, size: 22, color: cs.primary),
              ),
            ),
            for (final k in ExtraKey.values)
              key(k.label, enabled ? () => onKey(k) : null,
                  active: k == ExtraKey.ctrl && ctrlArmed, tip: k.name),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: IconButton(
                tooltip: 'Paste',
                visualDensity: VisualDensity.compact,
                onPressed: enabled ? onPaste : null,
                icon: const Icon(Icons.content_paste, size: 18),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
