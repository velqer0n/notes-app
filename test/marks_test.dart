import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/marks.dart';
import 'package:notty/data/models.dart';

void main() {
  String look(String t) => [
    for (final p in piecesOf(t))
      if (!p.sign)
        '${p.head > 0 ? 'h${p.head}' : ''}${p.bold ? 'b' : ''}'
            '${p.italic ? 'i' : ''}${p.high == null ? '' : 'm${p.high}'}'
            ':${t.substring(p.start, p.end)}',
  ].join('|');

  test('bold, italics, highlights, one in another, headings', () {
    expect(look('а **б** в'), ':а |b:б|: в');
    expect(look('*к* и ***оба***'), 'i:к|: и |bi:оба');
    expect(look('**а *б***'), 'b:а |bi:б');
    expect(look('==🟢да== при**ве**т'), 'm1:да|: при|b:ве|:т');
    expect(look('# Имя\nтекст'), 'h1:Имя|:\nтекст');
    expect(look('## Б **в**'), 'h2:Б |h2b:в');
  });

  test('what only looks like signs stays', () {
    for (final t in [
      '2*3*4 и 5 * 6 * 7',
      'a == b == c',
      '#тег и ** тут',
      '***',
      '**не закрыто',
      'https://x.ru/a*b*c и [[Имя *с* ним]]',
      '=====',
    ]) {
      expect(cleanMarks(t), t);
    }
    expect(cleanMarks('**https://x.ru/a**'), 'https://x.ru/a');
  });

  test('pieces cover the text whole', () {
    const t = '# А\n\nб **в *г*** ==🔴д==\n*е*\nж';
    final p = piecesOf(t);
    expect(p.map((x) => t.substring(x.start, x.end)).join(), t);
    expect(cleanMarks(t), 'А\n\nб в г д\nе\nж');
  });

  test('a style is put on and taken off', () {
    var r = toggleMark('один два три', 5, 8, MarkKind.bold);
    expect(r.text, 'один **два** три');
    expect(r.text.substring(r.start, r.end), 'два');
    r = toggleMark(r.text, r.start, r.end, MarkKind.italic);
    expect(r.text, 'один ***два*** три');
    r = toggleMark(r.text, r.start, r.end, MarkKind.bold);
    expect(r.text, 'один *два* три');
    r = toggleMark(r.text, r.start, r.end, MarkKind.italic);
    expect(r.text, 'один два три');
    // The word at the cursor; its spaces stay out.
    expect(toggleMark('один два', 6, 6, MarkKind.bold).text, 'один **два**');
    expect(toggleMark('а б в', 1, 4, MarkKind.bold).text, 'а **б** в');
    // Another colour instead of the first.
    r = toggleMark('слово', 0, 5, MarkKind.high);
    r = toggleMark(r.text, r.start, r.end, MarkKind.high, color: 2);
    expect(r.text, '==🔵слово==');
    expect(r.text.substring(r.start, r.end), 'слово');
    r = toggleMark(r.text, r.start, r.end, MarkKind.high, color: 2);
    expect(r.text, 'слово');
  });

  test('several lines get a pair each, old pairs inside go', () {
    final r = toggleMark('а **б** в\n\nг', 0, 12, MarkKind.bold);
    expect(r.text, '**а б в**\n\n**г**');
    final x = toggleMark('один ==два три== ч', 0, 10, MarkKind.bold);
    expect(cleanMarks(x.text), 'один два три ч');
  });

  test('with nothing chosen an empty pair waits, and goes again', () {
    final r = toggleMark('а ', 2, 2, MarkKind.bold);
    expect((r.text, r.start), ('а ****', 4));
    expect(toggleMark(r.text, 4, 4, MarkKind.bold).text, 'а ');
  });

  test('a heading: big, smaller, none', () {
    var r = toggleHead('а\nбв', 3, 3);
    expect((r.text, r.start), ('а\n# бв', 5));
    r = toggleHead(r.text, r.start, r.end);
    expect(r.text, 'а\n## бв');
    r = toggleHead(r.text, r.start, r.end);
    expect((r.text, r.start), ('а\nбв', 3));
  });

  test('signs mean something only where they were turned on', () {
    final n = Node(id: 'n', type: NodeType.note)..text = '**Имя**\nт';
    expect(n.displayTitle, '**Имя**');
    n.data['marks'] = true;
    expect(n.displayTitle, 'Имя');
    expect(n.searchText.contains('*'), isFalse);
    expect(marksForStory('# Г\n==🟢а== **б**'), 'Г\nа **б**');
  });
}
