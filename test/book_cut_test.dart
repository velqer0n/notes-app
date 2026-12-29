import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/book_cut.dart';
import 'package:notty/data/story.dart';

String para(int words, [String w = 'слово']) =>
    [for (var i = 0; i < words; i++) w].join(' ');

void main() {
  Map<String, List<FoundPart>> cuts(String t, {int size = 3000}) => {
    for (final c in bookCuts(t, size: size)) c.name: c.parts,
  };
  int words(List<FoundPart> l) => l.fold(0, (a, p) => a + countWords(p.text));

  test('numbers alone on a line, but not the numbers of pages', () {
    final book = [
      para(50),
      for (var i = 1; i <= 4; i++) ...['$i', para(900)],
    ].join('\n\n');
    final l = cuts(book)['По номерам']!;
    expect(
      [for (final p in l) p.title],
      ['', 'Глава 1', 'Глава 2', 'Глава 3', 'Глава 4'],
    );
    expect(words(l), 3650);
    final roman = [
      for (final n in ['I', 'II', 'III', 'IV']) ...['$n.', para(600)],
    ].join('\n');
    expect(cuts(roman)['По номерам'], hasLength(4));
    final scan = [
      for (var i = 1; i <= 40; i++) ...[para(200), '- $i -'],
    ].join('\n');
    expect(cuts(scan).keys, ['Поровну']);
  });

  test('names in capitals, not cries', () {
    final t = [
      for (final n in ['СИНИЙ ПРУД', '**Старый дом**', 'НОЧЬ']) ...[
        n,
        '',
        para(400),
        '',
        'СТОЙ!',
        '',
      ],
    ].join('\n');
    final l = cuts(t)['По названиям']!;
    expect([for (final p in l) p.title], ['СИНИЙ ПРУД', 'Старый дом', 'НОЧЬ']);
  });

  test('scenes are gathered, and by size nothing is lost', () {
    final t = [for (var i = 0; i < 30; i++) para(300)].join('\n\n* * *\n\n');
    final c = cuts(t);
    expect(c['По звёздочкам']!.length, inInclusiveRange(5, 6));
    expect(words(c['По звёздочкам']!), 9000);
    expect(c['Поровну'], hasLength(3));
    expect(words(c['Поровну']!), 9000);
    expect(bookCuts(para(200)), isEmpty);
  });
}
