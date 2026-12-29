import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart' show AttachmentKind, NodeType;
import 'package:notty/data/manga_archive.dart' show deleteChapters;
import 'package:notty/data/page_looks.dart' show pagePixels;
import 'package:notty/data/page_text.dart';
import 'package:notty/data/name_book.dart';
import 'package:notty/data/page_words.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/photo_look.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/comic_auto.dart';
import 'package:notty/services/comic_words.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/smart_translator.dart';
import 'package:notty/services/text_eyes.dart';
import 'package:notty/ui/manga/chapters_screen.dart';
import 'package:notty/ui/manga/comic_words_ui.dart';
import 'package:notty/ui/manga/manga_page.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/manga/page_words_screen.dart';
import 'package:notty/ui/who/photo_search.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Dark bars are lines to it; a black one says one thing, a red another.
class BarEyes implements TextEyes {
  static const _signs = [
    'H', 'e', 'l', 'o', ' ', 'K', 'a', 'n', 'W', 'h', 'r', 'i', 's', 'm', //
    'y', 't', '?',
  ];
  @override
  Future<Float32List> find(Float32List px, int w, int h) async =>
      Float32List.fromList([
        for (var i = 0; i < w * h; i++)
          px[i] < -0.9 && px[i + w * h] < -0.9 ? 1 : 0,
      ]);
  @override
  Future<Float32List> read(
    Float32List px,
    int w, {
    bool russian = false,
  }) async {
    final s = russian
        ? '?'
        : px.skip(px.length ~/ 3 * 2).any((v) => v < -0.6)
        ? 'Where is my hat?'
        : 'Hello Kano';
    return Float32List.fromList([
      for (final c in s.split('')) ...[
        _signs.indexOf(c) + 1.0,
        russian ? 0.2 : 0.99,
        0,
        1,
      ],
    ]);
  }

  @override
  List<String> signs({bool russian = false}) => _signs;
  @override
  Future<void> close() async {}
}

class Dict extends FakeLight {
  static int count = 0;
  @override
  Future<List<String>> translate(dir, ways, texts) async {
    count += texts.length;
    return [
      for (final t in texts)
        t.startsWith('Hello') ? 'Привет, Кана' : 'Где моя шляпа, Кана?',
    ];
  }
}

/// Two bubbles on a coloured page, and a bar right on the picture of the
/// first.
Future<Uint8List> comicPage(int i) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..drawColor(Color(0xFF3060A0 + i * 0x0A0000), BlendMode.src);
  void bubble(Rect bar, Color ink) => c
    ..drawOval(bar.inflate(60), Paint()..color = const Color(0xFFFFFFFF))
    ..drawRect(bar, Paint()..color = ink);
  bubble(const Rect.fromLTWH(180, 150, 440, 34), const Color(0xFF000000));
  bubble(const Rect.fromLTWH(300, 500, 200, 34), const Color(0xFF5A0000));
  final im = await rec.endRecording().toImage(800, 1100);
  final d = await im.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}

void main() {
  test('words said another way, whole and with their capital letter', () {
    const f = [('кана', 'Кано'), ('шляпа', 'шапка')];
    expect(
      withFixes('Шляпа! Где шляпа, Кана? Канат', f),
      'Шапка! Где шапка, Кано? Канат',
    );
    expect(evenCapitals(['Дождь скоро', 'КОНЧИТСЯ']), [
      'Дождь скоро',
      'кончится',
    ]);
    // Said loudly on purpose, or a name of two letters.
    expect(evenCapitals(['Это', 'БОМБА']), ['Это', 'БОМБА']);
    expect(evenCapitals(['СТОЙ', 'СТОИТ']), ['СТОЙ', 'СТОИТ']);
  });

  test('a bubble gives room, a word on the picture is left alone', () {
    const w = 400, h = 300;
    final p = Pixels(Uint8List(w * h * 4), w, h);
    void set(int x, int y, int v) {
      final o = (y * w + x) * 4;
      p.rgba[o] = p.rgba[o + 1] = p.rgba[o + 2] = v;
      p.rgba[o + 3] = 255;
    }

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final inside =
            (x - 120) * (x - 120) / 8100 + (y - 100) * (y - 100) / 3600 < 1;
        set(x, y, inside ? 255 : (x * 37 + y * 91) % 200);
      }
    }
    TextBlock at(double l, double t, double r, double b) => TextBlock([
      TextLine(LineBox([l, t, r, t, r, b, l, b]), 'Hi', 0.9),
    ], 'Hi');
    for (var y = 95; y < 105; y++) {
      for (var x = 90; x < 150; x += 3) {
        set(x, y, 0);
      }
    }
    final a = placeOf(at(90, 94, 150, 106), p);
    expect(a.on, true);
    expect(a.paper, 0xFFFFFF);
    // To the sides and up, and not out of the bubble.
    expect(a.room.w * w, greaterThan(90));
    expect(a.room.h * w, greaterThan(24));
    for (final (x, y) in [(a.room.l, a.room.t), (a.room.r, a.room.b)]) {
      final dx = x * w - 120, dy = y * w - 100;
      expect(dx * dx / 8100 + dy * dy / 3600, lessThan(1.15));
    }
    expect(placeOf(at(280, 200, 340, 212), p).on, false);
  });

  testWidgets('a comic is translated, put right and taken back', (t) async {
    WordsMaker.makeEyes = BarEyes.new;
    final parts = ExtraPart.pages.files;
    ExtraPart.pages.files = const [];
    addTearDown(() {
      WordsMaker.makeEyes = null;
      ExtraPart.pages.files = parts;
    });
    final (app, s) = await startApp(t);
    s.light = Dict();
    await setupVault(t);
    // The language is on the phone already.
    await io(t, () async {
      final d = Directory('${s.root.path}/parts/light');
      await d.create(recursive: true);
      for (final f in lightFiles['en-ru']!) {
        await File('${d.path}/${lightBare(f)}').writeAsString('x');
      }
    });
    final v = app.vault;
    late Uint8List one;
    await io(t, () async {
      one = await comicPage(0);
      final root = await tempDir();
      for (var c = 1; c <= 2; c++) {
        final a = Archive();
        for (var i = 0; i < 2; i++) {
          final b = await comicPage(c * 2 + i);
          a.addFile(ArchiveFile('$i.png', b.length, b));
        }
        File('${root.path}/Кит $c.zip')
            .writeAsBytesSync(ZipEncoder().encode(a));
      }
      await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    });
    final n = v.allNotes().single;
    final was = [for (final c in chaptersOf(n)) (c.att, c.size)];
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);

    // From the reader, the whole comic.
    unawaited(readManga(t.element(find.byType(Scaffold).first), n));
    await pumpUntil(t, find.byType(PagePicture));
    await pumpIo(t, rounds: 20);
    // The buttons are shown by a tap in the middle.
    if (find.byKey(const Key('mangaWords')).evaluate().isEmpty) {
      await t.tapAt(t.getCenter(find.byType(MangaReader)));
      await rest(t);
    }
    await t.tap(find.byKey(const Key('mangaWords')));
    await rest(t);
    await t.ensureVisible(find.byKey(const Key('wordsAll')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('wordsAll')));
    final job = ComicTranslator.of(v);
    for (var i = 0; i < 60; i++) {
      await pumpIo(t);
      if (job.lastOf(n) != null && job.taskOf(n) == null) break;
    }
    expect(job.lastOf(n)!.result, 'Переведено страниц: 4');
    expect(job.lastOf(n)!.failed, false);
    await pumpIo(t, rounds: 20);

    // Beside the pages, which are as they were; not among the files.
    final list = chaptersOf(n);
    expect([for (final c in list) (c.att, c.size)], was);
    expect(list.every((c) => c.words.keys.single == 'ru'), true);
    expect(chapterFiles(n), containsAll([for (final c in list) c.words['ru']]));
    PagePicture shown() =>
        t.widget<PagePicture>(find.byType(PagePicture).first);
    expect(shown().words!.words.map((b) => b.out), [
      'Где моя шляпа, Кана?',
      'Привет, Кана',
    ]);

    // Held on a phrase, the page is as it was drawn, and no menu comes.
    bool bare() => find
        .byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              '${w.painter.runtimeType}' == '_Paint' &&
              (w.painter as dynamic).words == null,
        )
        .evaluate()
        .isNotEmpty;
    final pic = find.byType(PagePicture).first;
    final box = t.getRect(pic);
    final b0 = shown().words!.words.first.box;
    final (iw, ih) = shown().image.chapter.sizes[shown().image.page];
    final wide = math.min(box.width, box.height * iw / ih);
    final spot = Offset(
      box.center.dx - wide / 2 + (b0.l + b0.r) / 2 * wide,
      box.center.dy - wide * ih / iw / 2 + (b0.t + b0.b) / 2 * wide,
    );
    expect(bare(), false);
    final finger = await t.startGesture(spot);
    await t.pump(const Duration(milliseconds: 700));
    expect(bare(), true);
    await finger.up();
    await t.pump(const Duration(milliseconds: 400));
    expect(bare(), false);
    expect(find.byType(BottomSheet), findsNothing);

    // Asked for again, nothing is done twice.
    final asked = Dict.count;
    await io(t, () => job.run(s, n, list, to: 'ru'));
    expect(Dict.count, asked);
    expect(job.lastOf(n)!.result, 'Всё уже было переведено');

    nav.popUntil((r) => r.isFirst);
    await t.pump(const Duration(seconds: 1));

    // A line of its own in the list, by the language and the translator.
    unawaited(openChapters(nav.context, n));
    await pumpIo(t);
    await rest(t);
    final a = list.first;
    final line = '${a.label} русский автоперевод лёгкий';
    expect(find.text(line), findsOneWidget);
    // The chapter itself is read as it is, its line — translated.
    await t.tap(find.byKey(Key('chapter_${a.id}')));
    await pumpUntil(t, find.byType(PagePicture));
    await pumpIo(t);
    expect(wordsShown(n), null);
    expect(shown().words, null);
    nav.pop();
    await rest(t);
    await t.tap(find.byKey(Key('chapterWords_${a.id}_ru')));
    await pumpUntil(t, find.byType(PagePicture));
    await pumpIo(t);
    expect(wordsShown(n), 'ru');
    if (find.byKey(const Key('mangaWords')).evaluate().isEmpty) {
      await t.tapAt(t.getCenter(find.byType(MangaReader)));
      await rest(t);
    }
    expect(find.text(line), findsOneWidget);
    nav.pop();
    await rest(t);
    // Deleted from the list: the chapter stays.
    final b = list.last;
    await t.tap(find.byKey(Key('chapterWordsDrop_${b.id}_ru')));
    await rest(t);
    await t.tap(find.text('УДАЛИТЬ'));
    await pumpIo(t);
    await rest(t);
    expect(find.byKey(Key('chapterWords_${b.id}_ru')), findsNothing);
    expect(chaptersOf(n).length, list.length);
    expect(wordsShown(n), 'ru');
    await io(t, () => job.run(s, n, chaptersOf(n), to: 'ru'));
    expect(chaptersOf(n).last.words.keys, ['ru']);
    nav.popUntil((r) => r.isFirst);
    await t.pump(const Duration(seconds: 1));

    // The smart one over the light one: not read anew, its own name.
    s.smart = FakeSmart()..silent = {'Hello'};
    final model = SmartPart.instance;
    await io(t, () => model.look(s));
    final before = Dict.count;
    await io(
      t,
      () => job.run(s, n, [chaptersOf(n).first], to: 'ru', smart: true),
    );
    expect(chaptersOf(n).first.by, {'ru': 'smart'});
    expect(
      wordsTitle(chaptersOf(n).first, 'ru'),
      '${a.label} русский автоперевод умный',
    );
    expect(s.smart!.asked.first, contains('comic page from English into Rus'));
    // What it would not say, the light one said.
    expect(Dict.count, greaterThan(before));
    late ChapterWords bright;
    await io(t, () async {
      bright = (await readWords(v, chaptersOf(n).first, 'ru'))!;
      // Back to the light words, for what is below.
      final x = ChapterWords('ru', from: 'en');
      await saveWords(v, s, n, chaptersOf(n).first.id, 'ru', null);
      await saveWords(v, s, n, chaptersOf(n).first.id, 'ru', x);
    });
    expect(bright.smart, bright.pages.keys.toSet());
    final spoken = [for (final b in bright.pages.values.first) b.out];
    expect(spoken.first, startsWith('умно '));
    expect(spoken.last, 'Привет, Кана');
    await io(t, () => job.run(s, n, [chaptersOf(n).first], to: 'ru'));
    expect(chaptersOf(n).first.by, isEmpty);
    s.smart = null;

    // One phrase by hand, one name everywhere.
    late ChapterWords w;
    await io(t, () async {
      w = (await readWords(v, chaptersOf(n).first, 'ru'))!;
    });
    final key = w.pages.keys.first;
    unawaited(
      editPageWords(
        nav.context,
        n,
        list.first,
        0,
        key,
        () async => one,
        onPicture: (_) async {},
      ),
    );
    await pumpUntil(t, find.byKey(const Key('wordsPage')));
    await rest(t);
    Future<void> open(int i) async {
      final at = t.getRect(find.byKey(const Key('wordsPage')));
      // The page is as wide as it is shown whole.
      final wide = (at.height * 800 / 1100).clamp(0.0, at.width);
      final high = wide * 1100 / 800;
      final b = w.pages[key]![i].box;
      await t.tapAt(
        at.topLeft +
            Offset(
              (at.width - wide) / 2 + (b.l + b.r) / 2 * wide,
              (at.height - high) / 2 + (b.t + b.b) / 2 * wide,
            ),
      );
      await rest(t);
    }

    await open(1);
    expect(find.text('Hello Kano'), findsOneWidget);
    await t.enterText(find.byKey(const Key('bubbleOut')), 'Здравствуй, Кана');
    await t.tap(find.byKey(const Key('bubbleOk')));
    await rest(t);
    await pumpIo(t, rounds: 20);
    await io(t, () async {
      w = (await readWords(v, chaptersOf(n).first, 'ru'))!;
    });
    expect(w.pages[key]![1].out, 'Здравствуй, Кана');
    expect(w.pages[key]![1].own, true);

    await open(1);
    await t.tap(find.byKey(const Key('bubbleFix')));
    await rest(t);
    await t.enterText(find.byType(TextField).last, 'Кана');
    await t.tap(find.text('ДАЛЬШЕ'));
    await rest(t);
    await t.enterText(find.byType(TextField).last, 'Кано');
    await t.pump();
    await t.tap(find.text('ЗАМЕНИТЬ ВЕЗДЕ'));
    await rest(t);
    for (var i = 0; i < 40; i++) {
      await pumpIo(t);
      if (find.textContaining('фраз ещё').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('фраз ещё: 6'), findsOneWidget);
    final said = <String>[];
    await io(t, () async {
      for (final c in chaptersOf(n)) {
        final w = (await readWords(v, c, 'ru'))!;
        said.addAll(w.pages.values.expand((l) => l).map((b) => b.out));
      }
    });
    expect(said.length, 8);
    expect(said.where((x) => x.contains('Кана')), isEmpty);
    expect(said.where((x) => x == 'Здравствуй, Кано').length, 1);
    expect(fixesOf(n), [('Кана', 'Кано')]);

    // A chapter that comes later is translated by itself, once.
    unawaited(comicWordsSheet(nav.context, n));
    await rest(t);
    await t.ensureVisible(find.byKey(const Key('wordsAuto')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('wordsAuto')));
    for (var i = 0; i < 40 && autoWordsOf(n) == null; i++) {
      await pumpIo(t);
    }
    expect(autoWordsOf(n)!.known.length, 2);
    expect(anyNewForWords(v), false);
    // As if one of them had come just now, without its words.
    final late_ = chaptersOf(n).last.id;
    await io(t, () => saveWords(v, s, n, late_, 'ru', null));
    await io(
      t,
      () => setAutoWords(
        v,
        n,
        AutoWords('', 'ru', false, {chaptersOf(n).first.id}),
      ),
    );
    expect(newForWords(v, n).single.id, late_);
    await t.pump(const Duration(seconds: 5));
    for (var i = 0; i < 80; i++) {
      await pumpIo(t);
      if (autoWordsOf(n)!.known.length == 2) break;
    }
    expect(autoWordsOf(n)!.known.length, 2);
    expect(chaptersOf(n).last.words.keys, ['ru']);
    expect(anyNewForWords(v), false);
    await io(t, () => setAutoWords(v, n, null));
    nav.popUntil((r) => r.isFirst);
    await rest(t);

    // Old files with words do not pile up.
    int files() =>
        n.attachments.where((a) => a.kind != AttachmentKind.image).length;
    expect(files(), 4, reason: '${n.attachments.map((a) => a.name)}');
    await t.pumpWidget(const SizedBox());

    // Gone with its chapter.
    await io(t, () async {
      await deleteChapters(v, n, {chaptersOf(n).first.id});
    });
    expect(files(), 2);
    await io(t, () => saveWords(v, s, n, chaptersOf(n).single.id, 'ru', null));
    expect(files(), 1);
    expect(chaptersOf(n).single.words, isEmpty);
    BackgroundWork.instance.tasks.clear();
  });

  testWidgets('a framed place on a photo, kept as a picture', (t) async {
    WordsMaker.makeEyes = BarEyes.new;
    final parts = ExtraPart.pages.files;
    ExtraPart.pages.files = const [];
    addTearDown(() {
      WordsMaker.makeEyes = null;
      ExtraPart.pages.files = parts;
    });
    final (_, s) = await startApp(t);
    s.light = Dict();
    await setupVault(t);
    // The language is on the phone already.
    await io(t, () async {
      final d = Directory('${s.root.path}/parts/light');
      await d.create(recursive: true);
      for (final f in lightFiles['en-ru']!) {
        await File('${d.path}/${lightBare(f)}').writeAsString('x');
      }
    });
    late Uint8List b;
    await io(t, () async => b = await comicPage(1));
    Uint8List? made;
    t
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PageWordsScreen(
              title: 'Фото',
              bytes: () async => b,
              words: const [],
              onPicture: (p) async => made = p,
            ),
          ),
        );
    await pumpUntil(t, find.byKey(const Key('wordsAdd')));
    await rest(t);
    await t.tap(find.byKey(const Key('wordsAdd')));
    await t.pump();
    await t.tap(find.byKey(const Key('frameOk')));
    await pumpUntil(t, find.byKey(const Key('bubbleOk')));
    await rest(t);
    expect(
      t.widget<TextField>(find.byKey(const Key('bubbleText'))).controller!.text,
      'Hello Kano',
    );
    expect(
      t.widget<TextField>(find.byKey(const Key('bubbleOut'))).controller!.text,
      'Привет, Кана',
    );
    await t.tap(find.byKey(const Key('bubbleOk')));
    await rest(t);
    await t.tap(find.byKey(const Key('wordsMore')));
    await rest(t);
    await t.tap(find.byKey(const Key('wordsPicture')));
    for (var i = 0; i < 60 && made == null; i++) {
      await pumpIo(t);
    }
    await io(t, () async {
      final a = (await pagePixels(b, 800))!,
          p = (await pagePixels(made!, 800))!;
      expect2(a.w == p.w && a.h == p.h);
      // The red bar in the frame is covered, the black one is not.
      int many(Pixels p, int red) {
        var n = 0;
        for (var o = 0; o < p.rgba.length; o += 4) {
          if ((p.rgba[o] - red).abs() < 4 && p.rgba[o + 1] < 4) n++;
        }
        return n;
      }

      expect2(many(a, 90) == 200 * 34 && many(p, 90) == 0);
      expect2(many(p, 0) >= 440 * 34);
    });
  });

  testWidgets('a note is looked for by the words on a photo', (t) async {
    WordsMaker.makeEyes = BarEyes.new;
    final parts = ExtraPart.pages.files;
    ExtraPart.pages.files = const [];
    addTearDown(() {
      WordsMaker.makeEyes = null;
      ExtraPart.pages.files = parts;
    });
    final (app, s) = await startApp(t);
    final light = s.light = Dict();
    await setupVault(t);
    late Uint8List b;
    await io(t, () async {
      b = await comicPage(1);
      await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Hello Kano и другие',
      );
      await app.vault.createNode(NodeType.note, null, title: 'Совсем о другом');
    });
    t
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => PhotoSearchScreen(b)));
    await pumpUntil(t, find.byKey(const Key('searchWords')));
    await rest(t);
    await t.ensureVisible(find.byKey(const Key('searchWords')));
    await rest(t);
    await t.tap(find.byKey(const Key('searchWords')));
    await pumpUntil(t, find.byKey(const Key('wordsAdd')));
    await rest(t);
    await pumpUntil(t, find.textContaining('чтобы искать по её словам'));
    // Nothing here to translate with.
    expect(find.byKey(const Key('wordsPlain')), findsNothing);
    await t.tap(find.byKey(const Key('wordsAdd')));
    await t.pump();
    await t.tap(find.byKey(const Key('frameOk')));
    await pumpUntil(t, find.byKey(const Key('bubbleFind')));
    await rest(t);
    expect(find.byKey(const Key('bubbleOut')), findsNothing);
    await t.tap(find.byKey(const Key('bubbleFind')));
    await rest(t);
    await t.tap(find.text('ДАЛЬШЕ'));
    await rest(t);
    await t.tap(find.byKey(const Key('findNotes')));
    await rest(t);
    await pumpUntil(t, find.textContaining('и другие', findRichText: true));
    expect(find.text('Совсем о другом', findRichText: true), findsNothing);
    expect(light.asked, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}

void expect2(bool ok) => ok ? null : throw StateError('not as expected');

Future<void> rest(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}
