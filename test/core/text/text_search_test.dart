import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/text/text_search.dart';

void main() {
  const String text = 'Cat cat concat\nCATALOG cat.';

  test('literal search, case and whole words', () {
    expect(findAll(text, 'cat', const SearchOptions()).length, 5);
    expect(findAll(text, 'cat', const SearchOptions(caseSensitive: true)).length, 3);
    expect(findAll(text, 'cat', const SearchOptions(wholeWord: true)).map((m) => m.start), [0, 4, 23]);
    // Regex characters are literal unless asked for.
    expect(findAll(text, 'cat.', const SearchOptions(caseSensitive: true)), [const SearchMatch(23, 27)]);
    expect(findAll(text, '', const SearchOptions()), isEmpty);
  });

  test('regular expressions, multi-line, invalid patterns', () {
    expect(findAll(text, r'^\w+', const SearchOptions(regex: true)).map((m) => m.start), [0, 15]);
    expect(findAll('aaa', 'x*', const SearchOptions(regex: true)), isEmpty); // empty matches skipped
    expect(() => findAll(text, '(', const SearchOptions(regex: true)), throwsFormatException);
  });

  test('replaceAll, literal and with groups', () {
    expect(replaceAll('a.b.c', '.', '-', const SearchOptions()), (text: 'a-b-c', count: 2));
    expect(
      replaceAll('john smith, ada lovelace', r'(\w+) (\w+)', r'$2 $1 $$', const SearchOptions(regex: true)),
      (text: r'smith john $, lovelace ada $', count: 2),
    );
    // Without regex, $1 is literal.
    expect(replaceAll('x', 'x', r'$1', const SearchOptions()).text, r'$1');
    expect(replaceAll('abc', 'z', 'y', const SearchOptions()), (text: 'abc', count: 0));
  });

  test('nextMatch wraps around', () {
    const List<SearchMatch> m = [SearchMatch(2, 3), SearchMatch(8, 9)];
    expect(nextMatch(m, 0), 0);
    expect(nextMatch(m, 3), 1);
    expect(nextMatch(m, 9), 0);
    expect(nextMatch(m, 8, backwards: true), 0);
    expect(nextMatch(m, 1, backwards: true), 1);
    expect(nextMatch(const [], 0), -1);
  });

  test('lines and columns', () {
    const String t = 'ab\ncde\n\nf';
    expect(lineColumn(t, 0), (line: 1, column: 1));
    expect(lineColumn(t, 4), (line: 2, column: 2));
    expect(lineColumn(t, t.length), (line: 4, column: 2));
    expect(lineCount(t), 4);
    expect(offsetOfLine(t, 1), 0);
    expect(offsetOfLine(t, 2), 3);
    expect(offsetOfLine(t, 4), 8);
    expect(offsetOfLine(t, 99), 8);
  });
}
