import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_text.dart';
import 'package:notty/data/photo_look.dart' show Pixels;
import 'package:notty/data/web_files.dart';
import 'package:notty/data/web_list.dart';
import 'package:notty/services/chapter_names.dart';
import 'package:notty/services/text_eyes.dart';

import 'fakes.dart';

/// Lines one under another; «!» in front: big letters.
List<TextLine> _page(List<String> l) => [
  for (final (i, s) in l.indexed)
    TextLine(
      LineBox([
        50, 60.0 + i * 60, 600, 60.0 + i * 60, //
        600, (s.startsWith('!') ? 100.0 : 90) + i * 60, 50,
        (s.startsWith('!') ? 100.0 : 90) + i * 60,
      ]),
      s.replaceFirst('!', ''),
      0.9,
    ),
];

/// One line on a page, read in two ways by the two networks.
class _TwoEyes implements TextEyes {
  final String latin, russian;
  _TwoEyes(this.latin, this.russian);

  @override
  Future<Float32List> find(Float32List px, int w, int h) async {
    final out = Float32List(w * h);
    for (var y = h ~/ 2; y < h ~/ 2 + 20; y++) {
      out.fillRange(y * w + 40, y * w + w - 40, 1);
    }
    return out;
  }

  @override
  Future<Float32List> read(
    Float32List px,
    int w, {
    bool russian = false,
  }) async => Float32List.fromList([
    for (var i = 1; i <= (russian ? this.russian : latin).length; i++) ...[
      i.toDouble(),
      russian ? 0.8 : 0.99,
    ],
  ]);

  @override
  List<String> signs({bool russian = false}) =>
      (russian ? this.russian : latin).split('');
  @override
  Future<void> close() async {}
}

void main() {
  test('drawn Russian letters that pass for Latin ones', () async {
    final px = Pixels(Uint8List(400 * 600 * 4), 400, 600);
    final l = await readForNames(
      _TwoEyes('TAABA 2. TNXAR BOAA', 'ГЛАВА 2. ТИХАЯ ВОДА'),
      px,
    );
    expect(pageTells(l).heading?.number, '2');
    expect(pageTells(l).heading?.name, 'ТИХАЯ ВОДА');
    final en = await readForNames(_TwoEyes('QUIET WATER', 'ОЦТЕТ'), px);
    expect(en.single.text, 'QUIET WATER');
  });

  test('what one page tells', () {
    final t = pageTells(
      _page([
        'Кано',
        'Том 2',
        'Содержание',
        'Глава 4: Тихая вода..........3',
        'Глава 5: Ветер……………47',
        'Глава 6: Берег....101',
      ]),
    );
    expect(t.volume, '2');
    expect(t.names, {'4': 'Тихая вода', '5': 'Ветер', '6': 'Берег'});
    expect(pageTells(_page(['Конец 1 тома'])).volume, '1');
    expect(pageTells(_page(['Конец второго дня'])).volume, '');
    final h = pageTells(_page(['!Глава 7', 'Перевод: команда']));
    expect((h.heading!.number, h.heading!.name), ('7', ''));
  });

  test('a list of chapters names them and tells what is after', () {
    WebFile l(int i, String s) =>
        WebFile(url: 'https://a.site/reader/114/$i', label: s, page: true);
    final x = WebChapterLists()
      ..add([
        l(590, '15 - 86 Имя'),
        l(590, 'Читать'),
        l(470, '15 - 85 Другое'),
        l(300, '15 - 84 Первое'),
      ]);
    const at = 'https://a.site/reader/114/470';
    expect(x.name('$at#page-3', (volume: '', number: '3', name: 'Кано')), (
      volume: '15',
      number: '85',
      name: 'Другое',
    ));
    expect([for (final f in x.after(at)) f.label], ['15 - 86 Имя']);
    expect(x.whole(at).first.label, '15 - 84 Первое');
    expect(x.after('https://a.site/reader/114/590'), isEmpty);
  });

  testWidgets('names are read off the pages, one\'s own stay', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final asked = <String>[];
    late Node n;
    late int done;
    await io(t, () async {
      n = await v.createNode(NodeType.note, null, title: 'Кано');
      setChapters(n, [
        Chapter(id: 'a', att: 'a', number: '4'),
        Chapter(id: 'b', att: 'b', number: '5'),
        Chapter(id: 'c', att: 'c', number: '6', name: 'Моё'),
        Chapter(id: 'd', att: 'd', name: 'Глава 4'),
        Chapter(id: 'e', att: 'e', number: '9'),
      ]);
      await v.save(n);
      final pages = {
        'a1': [
          'Том 2',
          'Глава 4: Вода...3',
          'Глава 5: Ветер...9',
          'Глава 6: Берег...12',
        ],
        'd4': ['!Глава 7', 'Берег'],
        'e0': ['Глава 3', 'Не та'],
        'e-1': ['Конец 3 тома'],
      };
      done = await nameChapters(v, n, ['a', 'b', 'c', 'd', 'e'], (c, i) async {
        asked.add('${c.id}$i');
        return _page(pages['${c.id}$i'] ?? const []);
      }, stopped: () => false);
    });
    final by = {for (final c in chaptersOf(n)) c.id: c};
    String say(String id) =>
        '${by[id]!.volume}|${by[id]!.number}|${by[id]!.name}';
    expect(say('a'), '2|4|Вода');
    expect(say('b'), '2|5|Ветер');
    expect(say('c'), '2|6|Моё');
    expect(say('d'), '|7|Берег');
    expect(say('e'), '3|9|');
    expect(done, 5);
    // The table has told of it: not opened.
    expect(asked.where((x) => x.startsWith('b')), isEmpty);
    expect(asked.where((x) => x.startsWith('c')), isEmpty);
  });
}
