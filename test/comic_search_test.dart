import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/comic_search.dart';
import 'package:notty/services/comic_words.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/save_chapters.dart';
import 'package:notty/ui/screens/search_screen.dart';

import 'fakes.dart';
import 'helpers.dart';
import 'page_words_test.dart' show BarEyes, Dict, comicPage;

void main() {
  testWidgets('words on the pages: found, and drawn into a saved chapter', (
    t,
  ) async {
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
    final job = ComicTranslator.of(v);

    // Only read: found by what is drawn.
    await io(t, () => job.run(s, n, [c()], to: readOnly));
    expect(job.lastOf(n)!.result, 'Прочитано страниц: 2');
    expect(c().words.keys, [readOnly]);
    unawaited(
      Navigator.push<void>(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => const SearchScreen()),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('searchField')));
    await t.enterText(find.byKey(const Key('searchField')), 'my  HAT');
    await pumpUntil(t, find.byKey(const Key('comicHit_0')));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Where is my hat?'), findsNWidgets(2));
    expect(find.text('Кит · Глава 1'), findsNWidgets(2));
    await t.tap(find.byKey(const Key('comicHit_1')));
    await pumpUntil(t, find.byType(MangaReader));
    expect(t.widget<MangaReader>(find.byType(MangaReader)).page, 1);
    await pumpIo(t, rounds: 10);
    final nav = t.state<NavigatorState>(find.byType(Navigator).first)..pop();
    await t.pump(const Duration(seconds: 1));

    // Translated, the translation is found as well.
    await io(t, () => job.run(s, n, [c()], to: 'ru'));
    await t.enterText(find.byKey(const Key('searchField')), 'шляпа');
    await pumpUntil(t, find.byKey(const Key('comicHit_0')));
    nav.pop();
    await t.pump(const Duration(seconds: 1));

    // Not looked at yet, it counts as 18+: found only when that is shown.
    Future<void> show(List<String> ages) => io(
      t,
      () => v.saveSettings(
        v.settings.copyWith(views: {...v.settings.views, Vault.agesKey: ages}),
      ),
    );
    int hits() => ComicSearch.of(v).find('шляпа', (_) => true).length;
    for (var i = 0; i < 40 && hits() == 0; i++) {
      await pumpIo(t);
    }
    expect(hits(), 2);
    await show(['ordinary']);
    expect(hits(), 0);
    await show(['ordinary', 'teen', 'adult']);
    expect(hits(), 2);

    // Saved with the words on the pages; the comic itself is as it was.
    final was = (c().att, c().size);
    unawaited(saveChapters(nav.context, n, [c()]));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const Key('saveWords')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('saveApart')));
    for (var i = 0; i < 100 && s.saved.isEmpty; i++) {
      await pumpIo(t);
    }
    expect((c().att, c().size), was);
    late Archive got;
    late img.Image drawn, plain;
    await io(t, () async {
      got = ZipDecoder().decodeBytes(s.saved.values.single);
      drawn = img.decodeJpg(got.files.first.content)!;
      plain = img.decodePng(await comicPage(0))!;
    });
    expect([for (final f in got.files) f.name], ['0001.jpg', '0002.jpg']);
    expect((drawn.width, drawn.height), (plain.width, plain.height));
    // The bar of the original is covered, the picture beside it is not.
    var dark = 0;
    for (var x = 200; x < 600; x++) {
      if (drawn.getPixel(x, 152).r < 60) dark++;
    }
    expect(dark, lessThan(200));
    expect((drawn.getPixel(20, 1000).b - 0xA0).abs(), lessThan(12));
    await t.pump(const Duration(seconds: 12));
  });
}
