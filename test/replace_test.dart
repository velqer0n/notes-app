import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/replace.dart';
import 'package:notty/data/story.dart';

void main() {
  int all(NoteReplace r) =>
      r.apply({for (var i = 0; i < r.hits.length; i++) i});
  Node note(String text) => Node(id: 'n', type: NodeType.note)..text = text;

  test('text, blocks and their titles; capitals are kept', () {
    final n = note('Кот и кот.\nКОТ, который');
    n.sections = [
      Section(title: 'Про кота', text: 'старый кот'),
      Section(title: 'б')
        ..blocks = [
          Block(kind: BlockKind.checks, text: '☐ кот\n☑ пёс'),
          Block(kind: BlockKind.table, text: 'имя\tкто\nТом\tкот'),
          Block(kind: BlockKind.quote, text: 'мяу', ref: 'кот'),
        ],
    ];
    final r = NoteReplace(n, 'кот', 'лис', wholeWord: true);
    expect(r.hits, hasLength(7));
    expect(all(r), 7);
    expect(n.text, 'Лис и лис.\nЛис, который');
    expect(n.sections[0].title, 'Про кота');
    expect(n.sections[0].text, 'старый лис');
    final b = n.sections[1].blocks;
    expect(b[0].text, '☐ лис\n☑ пёс');
    expect(b[1].text, 'имя\tкто\nТом\tлис');
    expect(b[2].ref, 'лис');
    expect(n.sections[1].text.contains('кот'), isFalse);
  });

  test('part of a word, letters as they are, places left out', () {
    final n = note('Наташа, Наташу, наташ');
    final r = NoteReplace(n, 'Наташ', 'Маш', matchCase: true);
    expect(r.hits, hasLength(2));
    expect(r.apply({1}), 1);
    expect(n.text, 'Наташа, Машу, наташ');
  });

  test('a link is pointed out', () {
    final r = NoteReplace(note('[[Кот]] и кот'), 'кот', 'x');
    expect(r.hits.map((h) => h.link), [true, false]);
  });

  test('a story: all parts, names, word counts; marks hold on', () {
    final n = note('')..data['template'] = 'story';
    n.sections = [
      Section(title: 'Кен идёт')
        ..write([Block(text: 'Кен шёл.\nПотом Кен сел.')], DateTime(2026)),
      Section(title: 'Два')..write([Block(text: 'Нет.')], DateTime(2026)),
      Section()..write([Block(text: 'Опять Кен.')], DateTime(2026)),
    ];
    final p = n.sections;
    setMarks(n, [
      StoryMark(
        part: p[0].id,
        index: 1,
        quote: 'Кен сел',
        color: 1,
        at: DateTime(2026),
      ),
    ]);
    expect(all(NoteReplace(n, 'Кен', 'Том Сойер')), 4);
    final s = storyParts(n);
    expect(s[0].title, 'Том Сойер идёт');
    expect(s[0].text, 'Том Сойер шёл.\nПотом Том Сойер сел.');
    expect(s[0].words, countWords(s[0].text));
    expect(s[1].edited, DateTime(2026));
    final m = marksOf(n).single;
    expect(m.quote, 'Том Сойер сел');
    expect(m.find(storyItems(s[0], 0)), isNotNull);
  });

  test('a long book is looked through at once', () {
    final n = note('')..data['template'] = 'story';
    final page = List.filled(
      60,
      'Кен шёл по дороге и думал о доме.',
    ).join('\n');
    n.sections = [
      for (var i = 0; i < 300; i++)
        Section()..write([Block(text: page)], DateTime(2026)),
    ];
    final w = Stopwatch()..start();
    final r = NoteReplace(n, 'кен', 'Том', wholeWord: true);
    expect(r.hits, hasLength(18000));
    all(r);
    expect(w.elapsedMilliseconds, lessThan(3000));
  });
}
