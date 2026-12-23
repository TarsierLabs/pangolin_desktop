/*
Copyright 2026 The Tarsier Desktop Authors

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

/// How to search.
class SearchOptions {
  final bool caseSensitive;
  final bool wholeWord;

  /// [query] is a regular expression (Dart syntax, multi-line: `^` and `$`
  /// match at line ends).
  final bool regex;

  const SearchOptions({this.caseSensitive = false, this.wholeWord = false, this.regex = false});
}

/// One match: [start] inclusive, [end] exclusive, and the groups for
/// `$1` … `$9` in replacements.
class SearchMatch {
  final int start;
  final int end;
  final List<String?> groups;

  const SearchMatch(this.start, this.end, [this.groups = const []]);

  @override
  bool operator ==(Object other) => other is SearchMatch && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'SearchMatch($start, $end)';
}

/// The pattern for [query]; throws [FormatException] for an invalid
/// regular expression.
RegExp searchPattern(String query, SearchOptions options) {
  String source = options.regex ? query : RegExp.escape(query);
  if (options.wholeWord) source = r'\b(?:' + source + r')\b';
  return RegExp(source, caseSensitive: options.caseSensitive, multiLine: true, unicode: options.regex);
}

/// Every non-empty match of [query] in [text], in order. At most [limit],
/// so a pattern like `.` on a huge file stays responsive.
List<SearchMatch> findAll(String text, String query, SearchOptions options, {int limit = 100000}) {
  if (query.isEmpty) return const [];
  final List<SearchMatch> result = [];
  for (final RegExpMatch m in searchPattern(query, options).allMatches(text)) {
    if (m.end == m.start) continue;
    result.add(SearchMatch(m.start, m.end, [for (int g = 1; g <= m.groupCount; g++) m.group(g)]));
    if (result.length >= limit) break;
  }
  return result;
}

/// [replacement] for [match]: with [regex], `$1` … `$9` insert groups and
/// `$$` a dollar sign; otherwise it is literal.
String expandReplacement(String replacement, SearchMatch match, {required bool regex}) {
  if (!regex) return replacement;
  return replacement.replaceAllMapped(RegExp(r'\$(\$|[1-9])'), (m) {
    if (m[1] == r'$') return r'$';
    final int g = int.parse(m[1]!);
    return g <= match.groups.length ? (match.groups[g - 1] ?? '') : '';
  });
}

/// [text] with every match replaced, and how many were.
({String text, int count}) replaceAll(String text, String query, String replacement, SearchOptions options) {
  final List<SearchMatch> matches = findAll(text, query, options, limit: 1 << 30);
  if (matches.isEmpty) return (text: text, count: 0);
  final StringBuffer b = StringBuffer();
  int last = 0;
  for (final SearchMatch m in matches) {
    b
      ..write(text.substring(last, m.start))
      ..write(expandReplacement(replacement, m, regex: options.regex));
    last = m.end;
  }
  b.write(text.substring(last));
  return (text: b.toString(), count: matches.length);
}

/// The index in [matches] of the first match at or after [offset]
/// (wrapping to the first), or before it with [backwards]; -1 if none.
int nextMatch(List<SearchMatch> matches, int offset, {bool backwards = false}) {
  if (matches.isEmpty) return -1;
  if (backwards) {
    for (int i = matches.length - 1; i >= 0; i--) {
      if (matches[i].start < offset) return i;
    }
    return matches.length - 1;
  }
  for (int i = 0; i < matches.length; i++) {
    if (matches[i].start >= offset) return i;
  }
  return 0;
}

/// 1-based line and column of [offset] in [text] (with `\n` endings).
({int line, int column}) lineColumn(String text, int offset) {
  final int end = offset.clamp(0, text.length);
  int line = 1;
  int lineStart = 0;
  for (int i = 0; i < end; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      line++;
      lineStart = i + 1;
    }
  }
  return (line: line, column: end - lineStart + 1);
}

int lineCount(String text) => '\n'.allMatches(text).length + 1;

/// The offset where 1-based [line] starts, clamped to the last line.
int offsetOfLine(String text, int line) {
  if (line <= 1) return 0;
  int current = 1;
  for (int i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      current++;
      if (current == line) return i + 1;
    }
  }
  final int lastBreak = text.lastIndexOf('\n');
  return lastBreak + 1;
}
