import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/rpc/models.dart';
import '../../core/rpc/rpc_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../agents/agent_cli.dart';
import '../agents/agent_session_tile.dart';
import '../agents/new_session_sheet.dart';
import '../chat/composer_logic.dart';
import '../desktops/activity.dart';
import '../desktops/capabilities.dart';
import '../terminal/terminal_controller.dart';
import '../terminal/terminal_look.dart';
import 'sessions_providers.dart';
import '../help/help_content.dart';
import '../help/help_screen.dart';

class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({
    super.key,
    required this.desktopId,
    required this.workspaceId,
    required this.workspaceName,
  });
  final String desktopId;
  final String workspaceId;
  final String workspaceName;

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  bool _creating = false;

  WorkspaceKey get _key => (desktopId: widget.desktopId, workspaceId: widget.workspaceId);

  void _open(Session s) => context.push(
      '/d/${widget.desktopId}/s/${s.id}?title=${Uri.encodeQueryComponent(s.title)}');

  void _project(String tab) => context.push(
      '/d/${widget.desktopId}/w/${widget.workspaceId}/p?name=${Uri.encodeQueryComponent(widget.workspaceName)}&tab=$tab');

  Future<void> _new() async {
    final choice = await showNewSessionSheet(context, widget.desktopId);
    if (!mounted) return;
    switch (choice) {
      case NewChatChoice():
        await _newChat();
      case NewAgentChoice():
        await _newAgent(choice);
      case null:
        break;
    }
  }

  Future<void> _newAgent(NewAgentChoice c) async {
    final hub = ref.read(hubProvider);
    if (hub == null || !hub.isKnown(widget.desktopId)) return;
    final g = phoneGrid(context);
    setState(() => _creating = true);
    try {
      final t = await openAgentCli(
        rpc: hub.rpc(widget.desktopId),
        cli: c.cli,
        workspaceId: widget.workspaceId,
        cols: g.cols,
        rows: g.rows,
        resume: c.resume,
        bypass: c.bypass,
        confirmBypass: () => confirmDialog(
          context,
          title: 'Bypass permissions?',
          body: bypassConfirmText(c.cli.name),
          confirm: 'Continue',
          destructive: true,
        ),
      );
      if (t == null || !mounted) return;
      if (c.bypass && c.cli.hasBypass) ref.read(bypassTerminalsProvider.notifier).add(t.id);
      await _openTerminal(t);
    } on RpcError catch (e) {
      _snack(e.readable);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _openTerminal(RemoteTerminal t) async {
    await context.push(
        '/d/${widget.desktopId}/t/${t.id}?title=${Uri.encodeQueryComponent(t.title)}');
    if (mounted) ref.invalidate(terminalsProvider(widget.desktopId));
  }

  Future<void> _closeTerminal(RemoteTerminal t) async {
    final ok = await confirmDialog(
      context,
      title: 'Close ${t.title.isEmpty ? 'agent' : t.title}?',
      body: 'This ends the agent CLI and everything running in its terminal.',
      confirm: 'Close',
      destructive: true,
    );
    final hub = ref.read(hubProvider);
    if (!ok || hub == null || !hub.isKnown(widget.desktopId)) return;
    try {
      await hub.rpc(widget.desktopId).call('terminal.close', {'terminal_id': t.id});
    } on RpcError catch (e) {
      _snack(e.readable);
    }
    ref.invalidate(terminalsProvider(widget.desktopId));
  }

  Future<void> _newChat() async {
    final hub = ref.read(hubProvider);
    if (hub == null || !hub.isKnown(widget.desktopId)) return;
    setState(() => _creating = true);
    try {
      final r = await hub
          .rpc(widget.desktopId)
          .call('session.new', {'workspace_id': widget.workspaceId});
      final s = Session.fromJson((r['session'] as Map).cast());
      ref.invalidate(sessionsProvider(_key));
      if (mounted) _open(s);
    } on RpcError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.readable)));
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _rename(Session s) async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: s.title),
    );
    final hub = ref.read(hubProvider);
    if (title == null || hub == null || !hub.isKnown(widget.desktopId)) return;
    try {
      await hub.rpc(widget.desktopId).call('session.rename', {'session_id': s.id, 'title': title});
      ref.invalidate(sessionsProvider(_key));
    } on RpcError catch (e) {
      _snack(e.readable);
    }
  }

  Future<void> _delete(Session s) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete session?',
      body: '"${s.title.isEmpty ? 'Untitled session' : s.title}" and its messages are deleted '
          'on the desktop. This cannot be undone.',
      confirm: 'Delete',
      destructive: true,
    );
    final hub = ref.read(hubProvider);
    if (!ok || hub == null || !hub.isKnown(widget.desktopId)) return;
    try {
      await hub.rpc(widget.desktopId).call('session.delete', {'session_id': s.id});
      ref.invalidate(sessionsProvider(_key));
    } on RpcError catch (e) {
      _snack(e.readable);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(sessionsProvider(_key));
    final caps = ref.watch(capabilitiesProvider(widget.desktopId));
    final busy = {
      for (final a in ref.watch(activityProvider(widget.desktopId)))
        if (a.workspaceId == widget.workspaceId) a.id,
    };
    final agents = caps.terminal
        ? [
            for (final t in ref.watch(terminalsProvider(widget.desktopId)).value ??
                const <RemoteTerminal>[])
              if (t.isAgent && t.workspaceId == widget.workspaceId) t,
          ]
        : const <RemoteTerminal>[];
    Future<void> refresh() {
      if (caps.terminal) ref.invalidate(terminalsProvider(widget.desktopId));
      return ref.refresh(sessionsProvider(_key).future);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.workspaceName, overflow: TextOverflow.ellipsis),
        actions: const [HelpButton(topic: HelpTopic.chat)],
        // Labeled shortcuts: easier to find than bare icons.
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              children: [
                _Shortcut(icon: Icons.difference_outlined, label: 'Changes', onTap: () => _project('changes')),
                _Shortcut(icon: Icons.folder_outlined, label: 'Files', onTap: () => _project('files')),
                _Shortcut(icon: Icons.commit, label: 'Git', onTap: () => _project('git')),
                _Shortcut(icon: Icons.terminal, label: 'Terminal', onTap: () => _project('terminal')),
                _Shortcut(
                  icon: Icons.public,
                  label: 'Browser',
                  onTap: () => context.push('/d/${widget.desktopId}/browser'),
                ),
                _Shortcut(
                  icon: Icons.speed,
                  label: 'Usage',
                  onTap: () => context.push('/d/${widget.desktopId}/usage'),
                ),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _creating ? null : _new,
        icon: _creating
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.add),
        label: const Text('New session'),
      ),
      body: Column(children: [
        const ConnectionStrip(),
        Expanded(
          child: data.when(
            loading: () => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            error: (e, _) =>
                ErrorPanel(message: e is RpcError ? e.readable : '$e', onRetry: refresh),
            data: (list) => RefreshIndicator(
              onRefresh: refresh,
              child: list.isEmpty && agents.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 100),
                      EmptyPanel(
                        title: 'No sessions yet',
                        body: 'Tap "New session" to chat with the JenderalCode agent '
                            'or start Claude Code, Codex and other agent CLIs.',
                        action: TextButton.icon(
                          onPressed: () => openHelp(context, HelpTopic.agents),
                          icon: const Icon(Icons.help_outline, size: 18),
                          label: const Text('How it works'),
                        ),
                      ),
                    ])
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                      children: [
                        if (agents.isNotEmpty) ...[
                          const Eyebrow('Agent CLI sessions'),
                          const SizedBox(height: 8),
                          for (final t in agents) ...[
                            AgentSessionTile(
                              t: t,
                              working: busy.contains(t.id),
                              onTap: () => _openTerminal(t),
                              onClose: t.isRemote ? () => _closeTerminal(t) : null,
                            ),
                            const SizedBox(height: 8),
                          ],
                          const SizedBox(height: 12),
                          const Eyebrow('JenderalCode chats'),
                          const SizedBox(height: 8),
                        ],
                        for (final s in list) ...[
                          _SessionTile(
                            s: s,
                            working: busy.contains(s.id),
                            onTap: () => _open(s),
                            onRename: () => _rename(s),
                            onDelete: () => _delete(s),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({
    required this.s,
    this.working = false,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });
  final Session s;
  final bool working;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final meta = [
      if (s.modelName != null) s.modelName!,
      '${s.messageCount} msg',
      if (working) 'working' else relativeTime(s.updatedAt),
    ].join(' · ');
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
          child: Row(children: [
            working
                ? const WorkingSpinner(size: 20)
                : Icon(Icons.chat_bubble_outline, size: 20, color: s.isYolo ? cs.error : cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(s.title.isEmpty ? 'Untitled session' : s.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              ),
              if (s.isYolo)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text('FULL ACCESS', style: mono(context, size: 10, color: cs.error)),
                ),
            ]),
            const SizedBox(height: 4),
            Text(meta, style: mono(context, size: 11.5, color: cs.onSurfaceVariant)),
              ]),
            ),
            PopupMenuButton<String>(
              tooltip: 'Session actions',
              icon: Icon(Icons.more_vert, size: 20, color: cs.onSurfaceVariant),
              onSelected: (v) => v == 'rename' ? onRename() : onDelete(),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(
                    value: 'delete', child: Text('Delete', style: TextStyle(color: cs.error))),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});
  final String initial;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final err = validateTitle(_c.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Rename session'),
        content: TextField(
          controller: _c,
          autofocus: true,
          maxLength: 200,
          decoration: InputDecoration(errorText: _error),
          onSubmitted: (_) => _submit(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: _submit, child: const Text('Rename')),
        ],
      );
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ActionChip(
          avatar: Icon(icon, size: 17),
          label: Text(label),
          onPressed: onTap,
        ),
      );
}
