import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/web_photos.dart';

void main() {
  // JavaScript takes the last of two functions called alike and says nothing:
  // every link of a page became a file once.
  test('no two functions of a page script are called alike', () {
    for (final s in [sniffScript, collectScript, collecting(links: true)]) {
      final seen = <String, int>{};
      for (final m in RegExp(
        r'^  function (\w+)\(',
        multiLine: true,
      ).allMatches(s)) {
        seen[m[1]!] = (seen[m[1]!] ?? 0) + 1;
      }
      expect(seen, contains('items'));
      expect([
        for (final e in seen.entries)
          if (e.value > 1) e.key,
      ], isEmpty);
    }
  });
}
