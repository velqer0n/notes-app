import 'dart:math';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/story.dart';
import 'package:notty/ui/export_text.dart';
import 'package:notty/ui/story/reader_look.dart';
import 'package:notty/ui/story/story_page.dart';
import 'package:notty/ui/story/story_sheets.dart' show sentenceAt;

final now = DateTime(2026, 12, 23, 12);

Section part(String title, String text, {String? id}) =>
    Section(id: id, title: title)..write([Block(text: text)], now);

Node story(List<Section> parts) => Node(
  id: 'n',
  type: NodeType.note,
  title: 'Клинок',
  data: {'template': 'story'},
)..sections = parts;

void main() {
  test('a part keeps its volume, notes and goal through saving', () {
    final s = part('Начало', 'Раз два три')
      ..vol = 'v1'
      ..draft = 'не забыть про меч'
      ..goal = 500;
    final back = Section.fromJson(
      (jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, dynamic>(),
    );
    expect(back.vol, 'v1');
    expect(back.draft, 'не забыть про меч');
    expect(back.goal, 500);
    expect(back.words, 3);
    expect(back.edited, now);
  });

  test('italic, bold and links are read, stray stars stay', () {
    String show(String s) => parseRuns(s)
        .map(
          (r) =>
              '${r.bold ? 'B' : ''}${r.italic ? 'I' : ''}'
              '${r.link != null ? 'L' : ''}(${r.text})',
        )
        .join();
    expect(show('Он *тихо* сказал'), '(Он )I(тихо)( сказал)');
    expect(show('**Стой!** Нет'), 'B(Стой!)( Нет)');
    expect(show('***оба***'), 'BI(оба)');
    expect(
      show('К [[Рукия]] и *к [[Ичиго]]*'),
      '(К )L(Рукия)( и )I(к )IL(Ичиго)',
    );
    expect(show('2 * 3 * 4'), '(2 * 3 * 4)');
    expect(show('слово* и сноска*'), '(слово* и сноска*)');
    expect(plainText('*а*\n**б**'), 'а\nб');
  });

  test('paragraphs, scene breaks and pictures are items in order', () {
    final s = Section()
      ..blocks = [
        Block(text: 'Первый\nВторой\n\nТретий\n***\nЧетвёртый'),
        Block(kind: BlockKind.image, ref: 'p1'),
        Block(text: 'После'),
      ];
    final items = storyItems(s, 0);
    expect(items.map((i) => i.kind.name), [
      'text', 'text', 'text', 'scene', 'text', 'image', 'text', //
    ]);
    expect(items[2].gap, isTrue);
    expect(items[1].gap, isFalse);
  });

  test('a part as one text and back: pictures stay in their places', () {
    final s = Section()
      ..blocks = [
        Block(text: 'До\nкартинки'),
        Block(kind: BlockKind.image, ref: 'p1', width: 0.5, text: 'подпись'),
        Block(text: 'После'),
        Block(kind: BlockKind.image, ref: 'p2'),
      ];
    final t = PartText.of(s);
    final back = t.toBlocks();
    expect(back.map((b) => '${b.kind.name}:${b.text}${b.ref}'), [
      'text:До\nкартинки',
      'image:подписьp1',
      'text:После',
      'image:p2',
    ]);
    expect(back[1].width, 0.5);
    // Offsets and items count the same way.
    final items = storyItems(s, 0);
    for (var i = 0; i < items.length; i++) {
      expect(t.indexAt(t.offsetOf(i) + 1), i, reason: '$i');
    }
    // Taken out of the text: gone from the part.
    final cut = t.text.replaceAll(t.pics.keys.first, '');
    expect(
      t.toBlocks(cut).where((b) => b.kind == BlockKind.image).map((b) => b.ref),
      ['p2'],
    );
  });

  test('the whole story as one text, or one part of it', () {
    final n =
        story([
            part('Утро', 'Он *встал*.', id: 'a')..vol = 'v',
            part('', 'К [[Рукия]].', id: 'b')..vol = 'v',
          ])
          ..text = 'О чём это'
          ..tags.add('черновик');
    setVolumes(n, [Volume(id: 'v', name: 'Том 1')]);
    expect(
      storyText(n),
      'Клинок\n\n\nО чём это\n\n\nТом 1\nУтро\n\nОн встал.\n\n\n'
      'Часть 2\n\nК Рукия.',
    );
    expect(storyText(n, only: 'b'), 'Часть 2\n\nК Рукия.');
  });

  test('a place is found again after text was added above', () {
    const text = 'Один был тут\nДва пошёл дальше\nТри вернулся';
    final p = Place.at('a', storyItems(part('', text), 0)[2], 0.4);
    final json = Place.fromJson(jsonDecode(jsonEncode(p.toJson())))!;
    final later = storyItems(part('', 'Новое\nЕщё новое\n$text'), 0);
    expect(later[json.find(later)].text, 'Три вернулся');
    // The paragraph itself is gone: about the same spot.
    final gone = storyItems(part('', 'Совсем\nдругое'), 0);
    expect(json.find(gone), 1);
  });

  test('splitting and joining carry bookmarks and the reading place', () {
    final n = story([part('Глава', 'А\nБ\nВ\nГ', id: 'a')..vol = '']);
    setMarks(n, [
      StoryMark(part: 'a', index: 0, quote: 'А', at: now),
      StoryMark(part: 'a', index: 2, quote: 'В', color: 1, at: now),
    ]);
    setPlace(n, const Place('a', 3, quote: 'Г'));
    final b = splitPart(
      n,
      'a',
      index: 2,
      before: [Block(text: 'А\nБ')],
      after: [Block(text: 'В\nГ')],
      now: now,
    );
    expect(storyParts(n).map((s) => s.text), ['А\nБ', 'В\nГ']);
    expect(marksOf(n).map((m) => (m.part, m.index)), [('a', 0), (b.id, 0)]);
    expect((placeOf(n)!.part, placeOf(n)!.index), (b.id, 1));

    expect(joinNext(n, 'a', now), isTrue);
    final one = storyParts(n).single;
    expect(storyItems(one, 0).map((i) => i.text), ['А', 'Б', 'В', 'Г']);
    expect(marksOf(n).map((m) => (m.part, m.index)), [('a', 0), ('a', 2)]);
    expect(placeOf(n)!.index, 3);
    expect(joinNext(n, 'a', now), isFalse);
  });

  test('a removed part waits and comes back; an old one is let go', () {
    final n = story([part('1', 'а', id: 'a'), part('2', 'б', id: 'b')]);
    removePart(n, 'a', now);
    expect(storyParts(n).map((s) => s.id), ['b']);
    expect(removedParts(n).single.$1.text, 'а');
    restorePart(n, 'a');
    expect(storyParts(n).map((s) => s.id), ['a', 'b']);
    expect(n.data.containsKey('cutParts'), isFalse);
    removePart(n, 'a', now);
    removePart(n, 'b', now.add(const Duration(days: 40)));
    expect(removedParts(n).map((r) => r.$1.id), ['b']);
  });

  test('parts follow their volumes; one of a lost volume is not lost', () {
    final n = story([
      part('в2', 'x')..vol = 'v2',
      part('в1', 'x')..vol = 'v1',
      part('нет такого', 'x')..vol = 'zzz',
    ]);
    setVolumes(n, [
      Volume(id: 'v1', name: 'Том 1'),
      Volume(id: 'v2', name: 'Том 2'),
    ]);
    expect(storyParts(n).map((s) => s.title), ['нет такого', 'в1', 'в2']);
  });

  group('cutting a long text', () {
    test('headings of all sorts, volumes, and what only looks like one', () {
      final f = findParts('''
Вступление от автора.
Том 1
Глава 1. Встреча
Он пришёл.
Часть людей ушла, а часть осталась.
Глава вторая
Она ушла.
Часть 3 была самой страшной!
ТОМ 2
Эпилог
Конец.
# Бонус
Ещё немного.''');
      expect(f.map((p) => p.title), [
        '',
        'Глава 1. Встреча',
        'Глава вторая',
        'Эпилог',
        'Бонус',
      ]);
      expect(f[1].text, contains('Часть людей ушла'));
      expect(f[2].text, contains('Часть 3 была самой страшной!'));
      expect(f[1].volume, 'Том 1');
      expect(f[3].volume, 'ТОМ 2');
    });

    test('the name over the chapters is not a part', () {
      const t =
          '# Ливень. Пятница\n\n## Глава 1. А\n\nраз\n\n## Глава 2\n\nдва';
      final (name, rest) = liftName(t)!;
      expect(name, 'Ливень. Пятница');
      expect(findParts(rest).map((p) => p.title), ['Глава 1. А', 'Глава 2']);
      expect(liftName('# Имя\n\nГлава 1\nраз\nГлава 2\nдва')!.$1, 'Имя');
      expect(liftName('# Имя\n\n# Глава 1\nраз\n# Глава 2\nдва')!.$1, 'Имя');
      // Parts themselves.
      expect(liftName('# Глава 1\nраз'), isNull);
      expect(liftName('# Один\nраз\n# Два\nдва'), isNull);
      expect(liftName('Просто текст'), isNull);
    });

    test('a heading with only lesser ones under it is a volume', () {
      final f = findParts(
        '# День 1\n\n## Глава 1\nа\n## Глава 2\nб\n# День 2\n\n## Глава 1\nв',
      );
      expect(f.map((p) => p.title), ['Глава 1', 'Глава 2', 'Глава 1']);
      expect(f.map((p) => p.volume), ['День 1', '', 'День 2']);
      // An empty part beside others stays a part.
      expect(findParts('# Один\n# Два\nдва').map((p) => p.title), [
        'Один',
        'Два',
      ]);
    });

    test('nothing is lost whatever is unticked', () {
      final f = findParts('Начало\nГлава 1\nраз\nГлава 2\nдва');
      final j = joinUnticked(f, {0, 2});
      expect(j.map((p) => p.title), ['', 'Глава 2']);
      expect(j.first.text, contains('Глава 1'));
      expect(j.first.text, contains('раз'));
    });

    test('added to a story with volumes', () {
      final n = story([part('Было', 'x')]);
      addParts(n, findParts('Том 5\nГлава 1\nа\nГлава 2\nб'), now);
      expect(volumesOf(n).single.name, 'Том 5');
      expect(storyParts(n).map((s) => s.title), ['Было', 'Глава 1', 'Глава 2']);
      expect(storyParts(n).last.vol, volumesOf(n).single.id);
    });
  });

  test('a text file in any of the usual encodings', () {
    const t = 'Ёжик — «привет», №5';
    expect(decodeTextFile(utf8.encode(t)), t);
    expect(
      decodeTextFile(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(t)])),
      t,
    );
    expect(
      decodeTextFile(
        Uint8List.fromList([
          0xFF, 0xFE, //
          for (final c in t.codeUnits) ...[c & 0xFF, c >> 8],
        ]),
      ),
      t,
    );
    // Windows-1251.
    expect(
      decodeTextFile(
        Uint8List.fromList([
          0xA8, 0xE6, 0xE8, 0xEA, 0x20, 0x97, 0x20, 0xAB, 0xEF, 0xF0, //
          0xE8, 0xE2, 0xE5, 0xF2, 0xBB, 0x2C, 0x20, 0xB9, 0x35,
        ]),
      ),
      t,
    );
  });

  test('words, times and their Russian endings', () {
    expect(countWords("кто-то сказал: «да» — 5 раз"), 5);
    // The same as by the pattern it was counted with before.
    final re = RegExp(r"[\p{L}\p{N}]+(?:[-'’][\p{L}\p{N}]+)*", unicode: true);
    const some = ['а', 'Ё', 'z', '7', '-', "'", '’', ' ', '\n', '«', '…'];
    const rare = ['қ', 'é', '漢', '𝒜', '😀', '\u0301', '\uE000', '—', '́', '٣'];
    final r = Random(1);
    for (var i = 0; i < 3000; i++) {
      final s = [
        for (var k = 0; k < 14; k++)
          (r.nextInt(4) == 0 ? rare : some)[r.nextInt(10)],
      ].join();
      expect(countWords(s), re.allMatches(s).length, reason: s);
    }
    expect(wordsLabel(1), '1 слово');
    expect(wordsLabel(12), '12 слов');
    expect(wordsLabel(1202), '1\u00a0202 слова');
    expect(partsLabel(21), '21 часть');
    expect(readingTime(180 * 65), '1 ч 5 мин');
  });

  test('found without case and ё, with the place of each', () {
    final hits = findInStory([
      part('', 'Ёлка горит'),
      part('', 'пусто\nУ елки. Елка!'),
    ], 'елк');
    expect(hits.map((h) => (h.part, h.index, h.start)), [
      (0, 0, 0),
      (1, 1, 2),
      (1, 1, 8),
    ]);
  });

  test('the sentence under the finger', () {
    const t = 'Он ушёл. «Стой!» — крикнула она. Тишина';
    String at(int i) {
      final (a, b) = sentenceAt(t, i);
      return t.substring(a, b);
    }

    expect(at(2), 'Он ушёл.');
    expect(at(t.length - 1), 'Тишина');
    expect(at(t.indexOf('она')), contains('крикнула она.'));
  });

  test('export: numbered parts, no stars, one part alone', () {
    final n = story([
      part('', 'Он *тихо* вошёл', id: 'a')..draft = 'тайная мысль',
      part('Ночь', 'Темно', id: 'b'),
    ]);
    final t = exportText(n);
    expect(t, contains('ЧАСТЬ 1'));
    expect(t, contains('Он тихо вошёл'));
    expect(t, contains('НОЧЬ'));
    expect(t, isNot(contains('тайная мысль')));
    expect(storyForExport(n, only: 'b').sections.single.title, 'Ночь');
  });

  test('the look is kept in the settings; nonsense is put right', () {
    const l = ReaderLook(mode: ReadMode.pages, size: 23, paper: 3, light: 0.2);
    final s = AppSettings.fromJson(
      (jsonDecode(
        jsonEncode(const AppSettings().copyWith(reader: l.toJson()).toJson()),
      ) as Map).cast<String, dynamic>(),
    );
    final b = ReaderLook.fromJson(s.reader);
    expect((b.mode, b.size, b.paper, b.light), (ReadMode.pages, 23, 3, 0.2));
    final odd = ReaderLook.fromJson({'size': 900, 'mode': 77, 'font': -1});
    expect((odd.size, odd.mode, odd.font), (40, ReadMode.scroll, 0));
  });

  testWidgets('pages: every line of every paragraph once, none too tall', (
    tester,
  ) async {
    final long = [
      for (var i = 0; i < 40; i++)
        List.filled(5 + i * 7 % 90, 'слово$i').join(' '),
    ].join('\n');
    final items = [
      StoryItem(ItemKind.heading, part: 0),
      ...storyItems(part('', long), 0),
      StoryItem(ItemKind.end, part: 0),
    ];
    for (final look in const [
      ReaderLook(mode: ReadMode.pages),
      ReaderLook(mode: ReadMode.pages, size: 34, line: 2.1, indent: false),
      ReaderLook(mode: ReadMode.pages, size: 13, justify: true, space: 0),
    ]) {
      const size = Size(320, 520);
      final pages = paginate(items, look, size, nameOf: (_) => 'Глава');
      final seen = <int, double>{};
      for (final p in pages) {
        expect(p, isNotEmpty);
        expect(
          p.fold(0.0, (a, s) => a + s.before + s.height),
          lessThanOrEqualTo(size.height + 0.1),
        );
        for (final s in p) {
          // Goes on exactly where the page before stopped.
          expect(s.top, closeTo(seen[s.at] ?? 0, 0.01));
          seen[s.at] = s.top + s.height;
        }
      }
      for (final p in pages) {
        for (final s in p) {
          expect(seen[s.at], closeTo(s.full, 0.5));
        }
      }
      expect(seen.length, 41);
    }
  });

  test('a part taken out keeps its day and comes back to its place', () {
    final n = Node(id: 'n', type: NodeType.note);
    addParts(n, const [
      FoundPart('1', 'а'),
      FoundPart('2', 'б'),
      FoundPart('3', 'в'),
    ], DateTime(2026, 5, 1));
    final ids = [for (final s in storyParts(n)) s.id];
    String order() => storyParts(n).map((s) => s.title).join();
    final day = DateTime(2026, 5, 2);
    removePart(n, ids[1], day);
    // Read twice: reading must not spend the day.
    expect(removedParts(n).single.$2, day);
    expect(removedParts(n).single.$2, day);
    removePart(n, ids[2], DateTime(2026, 5, 3));
    expect(removedParts(n), hasLength(2));
    expect(order(), '1');
    restorePart(n, ids[1]);
    expect(order(), '12');
    restorePart(n, ids[2]);
    expect(order(), '123');
    removePart(n, ids[0], day);
    restorePart(n, ids[0]);
    expect(order(), '123');
  });
}
