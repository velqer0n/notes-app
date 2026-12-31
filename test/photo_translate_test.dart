import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/services/comic_words.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/ui/manga/comic_words_ui.dart';
import 'package:notty/ui/manga/page_words_screen.dart';
import 'package:notty/ui/photo_translate.dart';
import 'package:notty/ui/screens/translator_screen.dart';

import 'fakes.dart';
import 'helpers.dart';
import 'page_words_test.dart' show BarEyes, Dict, comicPage;

void main() {
  late List<File> phone;
  setUp(() {
    WordsMaker.makeEyes = BarEyes.new;
    final parts = ExtraPart.pages.files;
    ExtraPart.pages.files = const [];
    addTearDown(() {
      WordsMaker.makeEyes = null;
      ExtraPart.pages.files = parts;
    });
  });

  Future<void> ready(WidgetTester t, FakeServices s) => io(t, () async {
    s.light = Dict();
    final d = Directory('${s.root.path}/parts/light');
    await d.create(recursive: true);
    for (final f in lightFiles['en-ru']!) {
      await File('${d.path}/${lightBare(f)}').writeAsString('x');
    }
    phone = [
      for (var i = 0; i < 2; i++)
        await File('${s.root.path}/shot$i.png')
            .writeAsBytes(await comicPage(i)),
    ];
  });

  Future<void> tap(WidgetTester t, String k) async {
    await t.ensureVisible(find.byKey(Key(k)));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(Key(k)));
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('from the translator: one photo at once, several in a row', (
    t,
  ) async {
    final (_, s) = await startApp(t);
    await setupVault(t);
    await ready(t, s);
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(builder: (_) => const TranslatorScreen()),
      ),
    );
    await t.pumpAndSettle();
    s.images.add(phone.first);
    await tap(t, 'trPhoto');
    await tap(t, 'trGallery');
    await pumpUntil(t, find.byType(PageWordsScreen));
    for (var i = 0; i < 40; i++) {
      await pumpIo(t);
    }
    expect(find.byKey(const Key('wordsMore')), findsOneWidget);
    Navigator.pop(t.element(find.byType(PageWordsScreen)));
    await t.pumpAndSettle();

    s
      ..pickMany = 9
      ..images.addAll(phone);
    await tap(t, 'trPhoto');
    await tap(t, 'trGallery');
    await pumpUntil(t, find.byType(PhotosWordsScreen));
    await tap(t, 'photosGo');
    for (
      var i = 0;
      i < 80 && find.byKey(const Key('photosSave')).evaluate().isEmpty ||
          i < 80 && find.textContaining('перевожу').evaluate().isNotEmpty;
      i++
    ) {
      await pumpIo(t);
    }
    expect(find.textContaining('переведено'), findsWidgets);
    expect(find.byKey(const Key('photosGo')), findsNothing);
    // Not downloaded yet: it asks before all is lost.
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Закрыть без скачивания?'), findsOneWidget);
    Navigator.pop(t.element(find.byType(AlertDialog)), false);
    await t.pump(const Duration(milliseconds: 400));
    await tap(t, 'photosSave');
    for (var i = 0; i < 20 && s.saved.length < 2; i++) {
      await pumpIo(t);
    }
    expect(s.saved.keys, ['shot0, перевод.jpg', 'shot1, перевод.jpg']);
    await pumpIo(t);
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byType(AlertDialog), findsNothing);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.byType(PhotosWordsScreen), findsNothing);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('photos of notes: the result lies beside, once', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    await ready(t, s);
    final v = app.vault;
    final job = await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final l = <PhotoIn>[];
      for (final f in phone) {
        final a = await v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: f.path.split('/').last,
        );
        l.add(PhotoIn(a.name, () => v.readAttachment(a.id), node: n));
      }
      final job = PhotosJob(v, s, l, from: '', to: 'ru', smart: false);
      await job.run();
      expectSync(
        [for (final x in l) x.state],
        [PhotoState.done, PhotoState.done],
      );
      expectSync(l.first.words.map((b) => b.out), [
        'Где моя шляпа, Кана?',
        'Привет, Кана',
      ]);
      await job.run();
      return job;
    });
    final n = v.allNotes().single;
    expect(
      [for (final a in n.attachments) a.name],
      ['shot0.png', 'shot1.png', 'shot0, перевод.jpg', 'shot1, перевод.jpg'],
    );
    // A phrase put right: the same picture anew, not one more.
    final was = n.attachments[2];
    await io(t, () async {
      final x = job.photos.first;
      x.words.first.out = 'Шапка';
      await job.draw(x);
      await job.keep(x);
      expectSync(await v.readAttachment(was.id), x.made);
    });
    expect(v.allNotes().single.attachments.length, 4);
    // A language that is not on the phone is said, not passed over.
    job.photos.first.state = PhotoState.waits;
    job.to = 'ja';
    await io(t, job.run);
    expect(job.photos.first.state, PhotoState.lacks);
    expect(job.lacks, 'en');
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('chapters are ticked in the sheet, only they are translated', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    await ready(t, s);
    final v = app.vault;
    await io(t, () async {
      final root = await tempDir();
      for (var c = 1; c <= 6; c++) {
        final b = await comicPage(c);
        final a = Archive()..addFile(ArchiveFile('0.png', b.length, b));
        File('${root.path}/Кит $c.zip')
            .writeAsBytesSync(ZipEncoder().encode(a));
      }
      await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    });
    final n = v.allNotes().single;
    final all = chaptersOf(n);
    unawaited(comicWordsSheet(t.element(find.byType(Scaffold).first), n));
    await t.pumpAndSettle();
    expect(find.text('Следующие 5 глав'), findsOneWidget);
    await tap(t, 'wordsPick');
    await tap(t, 'wordsPick_${all[1].id}');
    await tap(t, 'wordsPick_${all[3].id}');
    await tap(t, 'wordsPickGo');
    final job = ComicTranslator.of(v);
    for (var i = 0; i < 60; i++) {
      await pumpIo(t);
      if (job.lastOf(n) != null && job.taskOf(n) == null) break;
    }
    expect(
      [for (final c in chaptersOf(v.get(n.id)!)) c.words.containsKey('ru')],
      [false, true, false, true, false, false],
    );
    await t.pump(const Duration(seconds: 8));
  });
}
