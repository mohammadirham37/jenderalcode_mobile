import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/rpc/rpc_client.dart';

/// One agent at work on the desktop (§6.4 `Activity`): a JenderalCode chat
/// session running a turn, or an agent-CLI tab whose output is still flowing.
class AgentActivity {
  const AgentActivity({
    required this.workspaceId,
    required this.kind,
    required this.id,
    required this.title,
  });
  final String workspaceId;

  /// "chat" (id = session id) or "agent" (id = terminal id).
  final String kind;
  final String id;
  final String title;

  bool get isChat => kind == 'chat';

  /// Label for lists: "Chat: <title>" or the agent's name.
  String get label => isChat ? 'Chat: ${title.isEmpty ? 'agent' : title}' : (title.isEmpty ? 'Agent' : title);

  static List<AgentActivity> listFrom(Object? v) {
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is Map && e['workspace_id'] is String && e['id'] is String)
          AgentActivity(
            workspaceId: e['workspace_id'] as String,
            kind: e['kind'] is String ? e['kind'] as String : 'agent',
            id: e['id'] as String,
            title: e['title'] is String ? e['title'] as String : '',
          ),
    ];
  }
}

/// Agents working on one desktop, kept up to date by the `activity` event
/// (§6.3). Desktops before 0.1.27 do not report it: the list stays empty.
class ActivityController extends Notifier<List<AgentActivity>> {
  ActivityController(this.desktopId);
  final String desktopId;

  @override
  List<AgentActivity> build() {
    final hub = ref.watch(hubProvider);
    if (hub == null || !hub.isKnown(desktopId)) return const [];
    final rpc = hub.rpc(desktopId);
    final subs = <StreamSubscription<Object?>>[
      rpc.events
          .where((e) => e.name == 'activity')
          .listen((e) => state = AgentActivity.listFrom((e.data as Map?)?['activity'])),
      // Events sent while we were away are lost: ask again.
      hub.linkUp.where((id) => id == desktopId).listen((_) => refresh()),
    ];
    ref.onDispose(() {
      for (final s in subs) {
        s.cancel();
      }
    });
    Future.microtask(refresh);
    return const [];
  }

  Future<void> refresh() async {
    final hub = ref.read(hubProvider);
    if (hub == null || !hub.isKnown(desktopId)) return;
    try {
      final r = await hub.rpc(desktopId).call('activity.get');
      if (ref.mounted) state = AgentActivity.listFrom(r['activity']);
    } on RpcError {
      // Offline, or a desktop without activity reports.
    }
  }
}

final activityProvider =
    NotifierProvider.family<ActivityController, List<AgentActivity>, String>(ActivityController.new);

/// A small spinner for "an agent is working here".
class WorkingSpinner extends StatelessWidget {
  const WorkingSpinner({super.key, this.size = 16});
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: Theme.of(context).colorScheme.primary,
        ),
      );
}
