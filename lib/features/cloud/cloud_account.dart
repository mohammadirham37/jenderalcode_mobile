import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/models.dart';
import '../../core/rpc/rpc_client.dart';
import '../sessions/sessions_providers.dart';

/// Provider id of the desktop's built-in JenderalCode Cloud provider.
const cloudProviderId = 'jenderalcode-cloud';

const cloudSignInHint = 'Sign in with Google in JenderalCode Desktop → Provider Center.';
const cloudUpdateHint = 'Update JenderalCode Desktop to see this.';

/// The desktop answers methods it does not know with `bad_request`
/// "unknown method …".
bool isUnknownMethod(RpcError e) =>
    e.code == 'bad_request' && e.message.contains('unknown method');

/// `cloud.account`; an older desktop gives [CloudAccountInfo.unsupported].
Future<CloudAccountInfo> fetchCloudAccount(RpcClient rpc) async {
  try {
    return CloudAccountInfo.fromJson(await rpc.call('cloud.account'));
  } on RpcError catch (e) {
    if (isUnknownMethod(e)) return CloudAccountInfo.unsupported;
    rethrow;
  }
}

/// The desktop's JenderalCode Cloud account, per desktop.
final cloudAccountProvider =
    FutureProvider.autoDispose.family<CloudAccountInfo, String>((ref, desktopId) async {
  return fetchCloudAccount(rpcFor(ref, desktopId));
}, retry: (_, _) => null);

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "14 Jan 2027, 09:05" in local time.
String formatCloudDate(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.day} ${_months[l.month - 1]} ${l.year}, ${two(l.hour)}:${two(l.minute)}';
}

/// "in 3d 4h" / "in 2h 5m" / "in 7m"; null when past.
String? timeLeft(DateTime t, DateTime now) {
  final d = t.difference(now);
  if (d.isNegative) return null;
  if (d.inDays >= 1) return 'in ${d.inDays}d ${d.inHours % 24}h';
  if (d.inHours >= 1) return 'in ${d.inHours}h ${d.inMinutes % 60}m';
  if (d.inMinutes >= 1) return 'in ${d.inMinutes}m';
  return 'in <1m';
}

/// Title line of a pass card.
String passTitle(CloudPass p) => p.isFreeDaily
    ? 'Free today'
    : p.isFree
        ? 'Free'
        : (p.planName.isNotEmpty ? p.planName : p.planCode);

/// "14:30" in local time.
String clockTime(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}

/// Expiry line of a pass card.
String passExpiryLabel(CloudPass p, {DateTime? now}) {
  if (p.isFreeDaily) return 'Free today · resets at midnight';
  if (p.windowHours > 0) {
    final n = now ?? DateTime.now();
    final r = p.windowResetsAt;
    final window = r == null
        ? 'Per ${p.windowHours} h · starts with your next request'
        : 'Per ${p.windowHours} h · resets ${clockTime(r)}${timeLeft(r, n) == null ? '' : ' (${timeLeft(r, n)})'}';
    if (p.isFree) return window;
    final t = p.expiresAt;
    return t == null ? window : '$window · until ${formatCloudDate(t)}';
  }
  final t = p.expiresAt;
  if (t == null) return 'No expiry date';
  final left = timeLeft(t, now ?? DateTime.now());
  return left == null ? 'Expired ${formatCloudDate(t)}' : 'Expires ${formatCloudDate(t)} · $left';
}

/// "1,234".
String groupThousands(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// Compact chat line, e.g. "a@b.c · 87 requests left"; null when there is
/// nothing to show.
String? cloudChipText(CloudAccountInfo info) {
  if (!info.supported) return null;
  final a = info.account;
  if (!info.signedIn || a == null) {
    return info.error != null ? 'JenderalCode Cloud: ${info.error}' : 'JenderalCode Cloud: not signed in';
  }
  final n = a.requestsLeft;
  return '${a.email} · ${groupThousands(n)} request${n == 1 ? '' : 's'} left';
}
