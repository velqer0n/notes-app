import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/page_words.dart';
import 'package:notty/data/photo_look.dart' show Box;
import 'package:notty/services/comic_voice.dart';
import 'package:notty/services/comic_words.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/read_aloud.dart';
import 'package:notty/services/voice_engine.dart';
import 'package:notty/services/voice_store.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/manga/manga_page.dart';
import 'package:notty/ui/widgets/now_playing.dart';

import 'fakes.dart';
import 'helpers.dart';
import 'page_words_test.dart' show BarEyes, Dict, comicPage;
import 'read_aloud_test.dart' show FakeSound, FakeVoice, giveVoices;

void main() {
  final realBase = VoiceStore.base, realOwn = VoiceStore.own;
  late FakeVoice voice;
  late FakeSound sound;
  setUp(() {
    voice = FakeVoice();
    sound = FakeSound();
    ReadAloud.makeEngine = (_) => voice;
    ReadAloud.keep = Duration.zero;
    NowPlaying.makePlayer = () => sound;
    const zeros =
        '01d448afd928065458cf670b60f5a594d735af0172c8d67f22a81680132681ca';
    VoiceStore.base = [
      for (final f in realBase) VoiceFile(f.name, f.url, 10, zeros),
    ];
    VoiceStore.own = [
      for (final f in realOwn) VoiceFile(f.name, f.url, 10, zeros),
    ];
  });
  tearDown(() {
    VoiceStore.base = realBase;
    VoiceStore.own = realOwn;
  });

  test('what is said of a phrase', () {
    PageBubble b(String text, String out, {bool on = true}) => PageBubble(
      room: const Box(0, 0, 1, 1),
      size: 1,
      lines: const [Box(0, 0, 1, 1)],
      text: text,
      out: out,
      on: on,
    );
    final x = b('WHERE ARE\nYOU GOING?', 'Куда ты?');
    expect(comicSay(x, 'ru', translated: true), 'Куда ты?');
    expect(comicSay(x, 'en', translated: false), 'Where are you going?');
    expect(comicSay(b('…?!', ''), 'en', translated: false), '');
    expect(comicSay(b('どこへ\n行く', ''), 'ja', translated: false), 'どこへ行く');
    // Sounds drawn over the picture are left out until asked for.
    final boom = b('BOOM', 'БУМ', on: false);
    expect(boom.aloud, false);
    boom.said = true;
    expect(PageBubble.fromJson(boom.toJson()).aloud, true);
    expect(PageBubble.fromJson(boom.toJson()).on, false);
  });

  test('Japanese reaches the network with no sign lost', () {
    final index = List.filled(0xffff, -1);
    for (final (i, c)
        in '<>/ja.!?。、「」ーかきくけこさしすせそたちつてとはひふへほカハウトポ\u3099\u309a行 '
            .split('')
            .indexed) {
      index[c.codeUnitAt(0)] = i;
    }
    List<int> ids(String t) => speechIds(t, index, lang: 'ja');
    expect(ids('が'), ids('か\u3099'));
    expect(ids('ぢ'), ids('ち\u3099'));
    expect(ids('づ'), ids('つ\u3099'));
    expect(ids('ど'), ids('と\u3099'));
    expect(ids('ぱぽ'), ids('は\u309aほ\u309a'));
    expect(ids('ガ'), ids('カ\u3099'));
    expect(ids('ヴ'), ids('ウ\u3099'));
    expect(ids('か！？'), ids('か!?'));
    // «<ja>» and «</ja>» stand around, and a full stop where there is none.
    expect(ids('か。').length, 11);
    expect(ids('か').length, 11);
  });

  testWidgets('a comic is read aloud: as drawn, then translated', (t) async {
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
    await io(t, () => giveVoices(s));
    await io(t, () async {
      final d = Directory('${s.root.path}/parts/light');
      await d.create(recursive: true);
      for (final f in lightFiles['en-ru']!) {
        await File('${d.path}/${lightBare(f)}').writeAsString('x');
      }
    });
    final v = app.vault;
    await io(t, () async {
      final root = await tempDir();
      final a = Archive();
      for (var i = 0; i < 2; i++) {
        final b = await comicPage(i);
        a.addFile(ArchiveFile('$i.png', b.length, b));
      }
      File('${root.path}/Кит 1.zip').writeAsBytesSync(ZipEncoder().encode(a));
      await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    });
    final n = v.allNotes().single;
    Chapter c() => chaptersOf(n).single;
    unawaited(readManga(t.element(find.byType(Scaffold).first), n));
    await pumpUntil(t, find.byType(PagePicture));
    await pumpIo(t, rounds: 20);
    final r = ComicVoice.instance;
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await pumpIo(t);
      }
      expect(ok(), true);
      await t.pump(const Duration(milliseconds: 400));
    }

    // As it is drawn: read off the page, in English, and kept.
    if (find.byKey(const Key('mangaWords')).evaluate().isEmpty) {
      await t.tapAt(t.getCenter(find.byType(PagePicture).first));
      await t.pump(const Duration(milliseconds: 500));
    }
    await t.tap(find.byKey(const Key('mangaWords')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.ensureVisible(find.byKey(const Key('wordsSay')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('wordsSay')));
    await until(() => sound.played.isNotEmpty);
    expect(find.text('Where is my hat?'), findsOneWidget);
    expect(
      t.widget<PagePicture>(find.byType(PagePicture).first).mark,
      isNotNull,
    );
    expect(voice.langs.toSet(), {'en'});
    expect(c().words.keys, [readOnly]);
    // Not a translation: no line of its own, nothing to show.
    expect(n.data['wordsLang'], null);

    // To the end of the page, and the next one comes by itself.
    sound.done.add(null);
    await until(() => sound.played.length == 2);
    expect(r.now!.say, 'Hello Kano');
    sound.done.add(null);
    await until(() => sound.played.length == 3);
    expect(r.now!.page, 1);
    expect(find.text('2 из 2'), findsWidgets);
    // Back by hand: it goes on from the page turned to.
    r.step(-1);
    await until(() => r.now?.page == 0 && !r.waiting);

    // The order is put right and kept.
    await t.tap(find.byKey(const Key('comicSayMore')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('comicOrder')));
    await pumpUntil(t, find.byKey(const Key('orderDone')));
    await pumpIo(t);
    await t.pump(const Duration(milliseconds: 500));
    expect(r.playing, false);
    final grip = find.byIcon(Icons.drag_handle);
    final g = await t.startGesture(t.getCenter(grip.first));
    await t.pump(const Duration(milliseconds: 100));
    await g.moveBy(const Offset(0, 30));
    await t.pump(const Duration(milliseconds: 100));
    await g.moveBy(const Offset(0, 60));
    await t.pump(const Duration(milliseconds: 300));
    await g.up();
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    await t.tap(find.byKey(const Key('orderDone')));
    await pumpIo(t, rounds: 20);
    await t.pump(const Duration(milliseconds: 500));
    late ChapterWords w;
    for (var i = 0; i < 60; i++) {
      await pumpIo(t);
      await io(t, () async => w = (await readWords(v, c(), readOnly))!);
      if (w.ordered.any((x) => x.endsWith('!'))) break;
    }
    final first = w.pages.entries.firstWhere(
      (e) => w.ordered.contains('${e.key}!'),
    );
    expect(first.value.map((b) => b.text), ['Hello Kano', 'Where is my hat?']);

    // Translated and shown: what is said is the translation.
    await io(t, r.stop);
    await io(
      t,
      () => ComicTranslator.of(v).run(s, n, [c()], to: 'ru', from: 'en'),
    );
    await io(t, () async {
      n.data['wordsLang'] = 'ru';
      await v.save(n, touch: false);
    });
    sound.played.clear();
    voice.langs.clear();
    await io(t, () => r.start(s, v, n, c().id, 0));
    await until(() => sound.played.isNotEmpty);
    expect(r.now!.say, 'Где моя шляпа, Кана?');
    expect(voice.langs.toSet(), {'ru'});

    // Closed with the comic.
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await until(() => find.byType(PagePicture).evaluate().isEmpty);
    await pumpIo(t);
    expect(r.active, false);
    await t.pump(const Duration(seconds: 5));
  });
}
