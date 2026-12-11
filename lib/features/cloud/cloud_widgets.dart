import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/models.dart';
import '../../core/rpc/rpc_client.dart';
import '../../core/theme/app_theme.dart';
import 'cloud_account.dart';

/// The desktop's JenderalCode Cloud account (`cloud.account`): email,
/// requests left and each pass. Loads when shown; the refresh button (or the
/// screen's pull-to-refresh) asks again.
class CloudAccountCard extends ConsumerWidget {
  const CloudAccountCard({super.key, required this.desktopId});
  final String desktopId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final data = ref.watch(cloudAccountProvider(desktopId));
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.cloud_outlined, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('JenderalCode Cloud', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
            IconButton(
              tooltip: 'Refresh',
              visualDensity: VisualDensity.compact,
              icon: data.isLoading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.5))
                  : Icon(Icons.refresh, size: 18, color: cs.onSurfaceVariant),
              onPressed: data.isLoading ? null : () => ref.invalidate(cloudAccountProvider(desktopId)),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: switch (data) {
              AsyncData(:final value) => _Body(info: value),
              AsyncError(:final error) => _Note(
                  text: error is RpcError ? error.readable : '$error',
                  color: cs.error,
                ),
              _ => _Note(text: 'Loading…', color: cs.onSurfaceVariant),
            },
          ),
        ]),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.info});
  final CloudAccountInfo info;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (!info.supported) return _Note(text: cloudUpdateHint, color: cs.onSurfaceVariant);
    final a = info.account;
    final err = info.error;
    if (!info.signedIn || a == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (err != null) _Note(text: err, color: cs.error),
        if (!info.signedIn) _Note(text: cloudSignInHint, color: cs.onSurfaceVariant),
      ]);
    }
    final active = [for (final p in a.passes) if (!p.exhausted) p];
    final used = [for (final p in a.passes) if (p.exhausted) p];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(a.email, style: mono(context, size: 12, color: cs.onSurfaceVariant)),
      const SizedBox(height: 10),
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(groupThousands(a.requestsLeft),
            style: mono(context, size: 30, weight: FontWeight.w600,
                color: a.requestsLeft > 0 ? cs.onSurface : cs.error)),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Text(a.requestsLeft == 1 ? 'request left' : 'requests left',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        ),
      ]),
      if (a.expiresAt != null && !a.passes.every((p) => p.isFreeDaily))
        Text('Until ${formatCloudDate(a.expiresAt!)}',
            style: mono(context, size: 11, color: cs.onSurfaceVariant)),
      if (err != null) _Note(text: err, color: cs.error),
      if (a.passes.isEmpty)
        _Note(text: 'No active pass. Buy a plan in JenderalCode Desktop → Provider Center.',
            color: cs.onSurfaceVariant),
      for (final p in [...active, ...used]) ...[const SizedBox(height: 12), _PassBar(p: p)],
    ]);
  }
}

class _PassBar extends StatelessWidget {
  const _PassBar({required this.p});
  final CloudPass p;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = p.leftFraction;
    final color = p.exhausted || f <= 0.1
        ? cs.error
        : f <= 0.3
            ? const Color(0xFFD9A441)
            : cs.primary;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(passTitle(p),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
        ),
        Text(
          p.exhausted
              ? 'used up'
              : '${groupThousands(p.requestsLeft)} / ${groupThousands(p.requestsTotal)}',
          style: mono(context, size: 12, color: color),
        ),
      ]),
      const SizedBox(height: 4),
      ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: p.exhausted ? 0 : f,
          minHeight: 5,
          color: color,
          backgroundColor: cs.surfaceContainerHigh,
        ),
      ),
      const SizedBox(height: 3),
      Text(passExpiryLabel(p), style: mono(context, size: 11, color: cs.onSurfaceVariant)),
    ]);
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.color});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(text, style: TextStyle(fontSize: 12.5, height: 1.35, color: color)),
      );
}

/// One line under the chat's app bar while the session uses JenderalCode
/// Cloud: "email · N requests left". Hidden on desktops without
/// `cloud.account` and while the first answer is pending.
class CloudChatLine extends ConsumerWidget {
  const CloudChatLine({super.key, required this.desktopId});
  final String desktopId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final info = ref.watch(cloudAccountProvider(desktopId)).value;
    final text = info == null ? null : cloudChipText(info);
    if (text == null) return const SizedBox.shrink();
    final a = info!.account;
    final low = a != null && a.requestsLeft <= 0;
    final color = info.signedIn && a != null && !low ? cs.onSurfaceVariant : cs.error;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 5, 14, 5),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      child: Row(children: [
        Icon(Icons.cloud_outlined, size: 14, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: color)),
        ),
      ]),
    );
  }
}
