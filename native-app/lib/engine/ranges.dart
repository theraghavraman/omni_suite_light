/// Parses page ranges such as "1-3, 5, 8-" into groups of 1-based page
/// numbers. An empty string means every page. Throws [FormatException] with a
/// readable message when the text is not a valid range list.
List<List<int>> parsePageGroups(String text, int pageCount) {
  final t = text.trim();
  if (t.isEmpty) return [List.generate(pageCount, (i) => i + 1)];
  final groups = <List<int>>[];
  for (final raw in t.split(RegExp(r'[,;]'))) {
    final part = raw.trim().toLowerCase();
    if (part.isEmpty) continue;
    final m = RegExp(r'^(\d+|end)?\s*(?:(-)\s*(\d+|end)?)?$').firstMatch(part);
    if (m == null || (m.group(1) == null && m.group(2) == null)) {
      throw FormatException('"$raw" is not a page or a range like 2-5.');
    }
    int resolve(String? s, int fallback) => s == null ? fallback : (s == 'end' ? pageCount : int.parse(s));
    final start = resolve(m.group(1), 1);
    final end = m.group(2) == null ? start : resolve(m.group(3), pageCount);
    if (start < 1 || end < 1 || start > pageCount || end > pageCount) {
      throw FormatException('"${raw.trim()}" is outside this PDF, which has $pageCount pages.');
    }
    groups.add(start <= end ? [for (var p = start; p <= end; p++) p] : [for (var p = start; p >= end; p--) p]);
  }
  if (groups.isEmpty) throw const FormatException('Type at least one page number.');
  return groups;
}

/// All pages named in [text], in order, without repeats.
List<int> parsePageList(String text, int pageCount) {
  final seen = <int>{};
  return [for (final g in parsePageGroups(text, pageCount)) for (final p in g) if (seen.add(p)) p];
}
