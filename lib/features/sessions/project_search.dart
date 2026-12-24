import '../../core/rpc/models.dart';

/// Projects matching a search: every word of [query] must appear in the
/// project's name or folder path (case-insensitive). Name matches come
/// first (names starting with the query before the rest), then path-only
/// matches; otherwise the original order is kept. An empty query keeps all.
List<Workspace> filterWorkspaces(List<Workspace> all, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return all;
  final q = words.join(' ');
  int rank(Workspace w) {
    final name = w.name.toLowerCase();
    if (name.startsWith(q)) return 0;
    if (words.every(name.contains)) return 1;
    return 2;
  }

  final hits = <(int, int, Workspace)>[];
  for (var i = 0; i < all.length; i++) {
    final w = all[i];
    final hay = '${w.name}\n${w.rootPath}'.toLowerCase();
    if (words.every(hay.contains)) hits.add((rank(w), i, w));
  }
  hits.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return [for (final h in hits) h.$3];
}
