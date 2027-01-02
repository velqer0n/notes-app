import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/pdf_pages.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/pc_link.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/manga/phone_folder_screen.dart';
import 'package:notty/ui/pc_files_screen.dart';
import 'package:notty/ui/pdf/pdf_reader.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/pc_link_screen.dart';
import 'package:pdfrx/pdfrx.dart';

import 'fakes.dart';
import 'helpers.dart';

List<int> _zip(int pages, int seed) {
  final a = Archive();
  for (var i = 1; i <= pages; i++) {
    final b = img.encodePng(
      img.Image(width: 30, height: 45)
        ..clear(img.ColorRgb8(seed * 20 % 255, i * 30 % 255, 90)),
    );
    a.addFile(ArchiveFile('$i.png', b.length, b));
  }
  return ZipEncoder().encode(a);
}

/// A PDF of [n] pictures.
Future<void> _comic(File to, int n, {int seed = 0}) async {
  final dir = await tempDir();
  await photosToPdf([
    for (var i = 0; i < n; i++)
      File('${dir.path}/$i.jpg')..writeAsBytesSync(
        img.encodeJpg(
          img.Image(width: 60, height: 90)
            ..clear(img.ColorRgb8(i * 20, seed, 80)),
        ),
      ),
  ], to);
}

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t, rounds: 25);
  await t.pump(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
}

Future<void> _until(WidgetTester t, bool Function() ok) async {
  for (var i = 0; i < 60 && !ok(); i++) {
    await _settle(t);
  }
  expect(ok(), isTrue);
}

Future<void> _open(WidgetTester t, Widget w) async {
  unawaited(
    Navigator.push<void>(
      t.element(find.byType(Scaffold).last),
      MaterialPageRoute(builder: (_) => w),
    ),
  );
  await _settle(t);
}

Future<void> _close(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await pumpIo(t, rounds: 10);
    await t.pump(const Duration(seconds: 3));
  }
}

void main() {
  test('names of one thing, whatever the number looks like', () {
    ChapterName? s(String x) => splitSeries(x);
    expect(s('Ливень день первый')?.title, 'Ливень');
    expect(s('Ливень день первый')?.number, '1');
    expect(s('Ливень день двадцать третий')?.number, '23');
    expect(s('Большой побег часть вторая')?.title, 'Большой побег');
    expect(s('Большой побег часть вторая')?.number, '2');
    expect(s('Удача 3 Начало пути')?.title, 'Удача');
    expect(s('Удача 3 Начало пути')?.name, 'Начало пути');
    expect(s('Удача - 2-й том')?.title, 'Удача');
    expect(s('Последний герой'), isNull);

    expect(
      seriesOf([
        'Ливень день второй',
        'Ливень день первый',
        'Удача 1 Начало',
        'Удача 2 Конец',
        'Письмо',
        '20240101_120000',
        '20240101_130000',
        'IMG_1',
        'IMG_2',
        'Ливень',
      ]),
      {
        'Ливень': [0, 1, 9],
        'Удача': [2, 3],
      },
    );
    // Alone a number in the middle is no chapter.
    expect(nameChapters(['Отчёт 3 квартал']), [null]);
    expect(
      nameChapters(['Удача 1 Начало', 'Удача 2 Конец']).map((n) => n?.number),
      ['1', '2'],
    );
  });

  test('two stories in one folder part by their names', () async {
    final root = await tempDir();
    for (final (i, n) in const [
      'Ливень день первый',
      'Ливень день второй',
      'Удача 1 Начало',
      'Удача 2 Конец',
    ].indexed) {
      File('${root.path}/$n.zip').writeAsBytesSync(_zip(2, i));
    }
    for (final n in ['Урок 1.mp3', 'Урок 2.mp3', 'Письмо.txt']) {
      File('${root.path}/$n').writeAsStringSync(n);
    }
    final f = (await scanFolder(root))!;
    final ch = f.groups.where((g) => g.kind == FoundKind.chapters).toList();
    expect(ch.map((g) => g.title), ['Ливень', 'Удача']);
    expect(ch.first.items.map((i) => i.chapter!.number), ['1', '2']);
    final files = f.groups.where((g) => g.kind == FoundKind.files).toList();
    expect(files, hasLength(2));
    expect(files.map((g) => g.title), contains('Урок'));

    final (_, v) = await newVault();
    await takeIn(v, f, null, await tempDir());
    expect(v.allNotes().map((n) => n.title), containsAll(['Ливень', 'Удача']));
    expect(
      v.allNotes().firstWhere((n) => n.title == 'Урок').attachments,
      hasLength(2),
    );
  });

  test('series in a folder inside keep that folder', () async {
    final root = await tempDir();
    final d = Directory('${root.path}/Записи')..createSync();
    for (final n in ['Урок 1', 'Урок 2', 'Лекция 1', 'Лекция 2']) {
      File('${d.path}/$n.mp3').writeAsStringSync(n);
    }
    final (_, v) = await newVault();
    await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    final folder = v.all.singleWhere((n) => n.isFolder);
    expect(folder.title, 'Записи');
    expect(v.allNotes().map((n) => n.parentId).toSet(), {folder.id});
  });

  test('groups put together lose no chapter of the same number', () async {
    final root = await tempDir();
    File('${root.path}/Кит 1.zip').writeAsBytesSync(_zip(2, 1));
    File('${root.path}/Чайка 1.zip').writeAsBytesSync(_zip(3, 2));
    final f = (await scanFolder(root))!;
    expect(f.groups, hasLength(2));
    f.groups.first.join(f.groups.removeLast());
    final (_, v) = await newVault();
    final r = await takeIn(v, f, null, await tempDir());
    expect(r.chapters, 2);
    expect(chaptersOf(v.allNotes().single), hasLength(2));

    // And the ticked apart.
    final g = (await scanFolder(root))!.groups.first;
    g.items.add(FoundItem(g.items.first.files, chapter: g.items.first.chapter));
    g.items.first.on = false;
    final apart = g.split('Другое');
    expect((g.items.length, apart.items.length, apart.title), (1, 1, 'Другое'));
  });

  test(
    'another PDF under a number already here is not said to be taken',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final temp = await tempDir();
      await preparePdf(temp);
      final (_, v) = await newVault();
      final told = <String>[];
      for (final seed in [0, 90]) {
        final root = await tempDir();
        await _comic(File('${root.path}/Ворон 1.pdf'), 9, seed: seed);
        await takeIn(
          v,
          (await scanFolder(root, look: lookAtPdf))!,
          null,
          temp,
          onTaken: (f) async => told.add(f.file.path),
          draw: (pdf, zip, go) => pdfToPages(
            () => PdfDocument.openFile(pdf.path),
            zip,
            temp,
            (f) async => f,
            go,
          ),
        );
      }
      expect(told, hasLength(1));
    },
  );

  test('only the ticked are looked at, each given one is told of', () async {
    final root = await tempDir();
    Directory('${root.path}/А/Б').createSync(recursive: true);
    for (final n in ['x.txt', 'А/y.txt', 'А/Б/z.txt', 'А/w.txt']) {
      File('${root.path}/$n').writeAsStringSync(n);
    }
    final only = {'${root.path}/x.txt', '${root.path}/А/Б'};
    expect(commonFolder(only), root.path);
    final f = (await scanFolder(root, only: only))!;
    expect(
      [for (final g in f.groups) ...g.items].map((i) => i.files.single.path),
      unorderedEquals(['x.txt', 'А/Б/z.txt']),
    );

    final (_, v) = await newVault();
    final given = (await scanFolder(
      Directory('/С компьютера'),
      given: [
        (File('${root.path}/x.txt'), 'x.txt'),
        (File('${root.path}/А/y.txt'), 'Папка/y.txt'),
      ],
    ))!;
    final told = <String>[];
    await takeIn(
      v,
      given,
      null,
      await tempDir(),
      onTaken: (f) async {
        told.add(f.name);
        await f.file.delete();
      },
    );
    expect(told, unorderedEquals(['x.txt', 'y.txt']));
    expect(v.allNotes(), hasLength(2));
  });

  test('photos made lighter are not called exact copies', () async {
    final root = await tempDir();
    File('${root.path}/a.png').writeAsBytesSync(List.filled(500, 1));
    final temp = await tempDir();
    final (_, v) = await newVault();
    Future<TakenIn> take() async => takeIn(
      v,
      (await scanFolder(root))!,
      null,
      temp,
      small: (f) async =>
          File('${temp.path}/s.webp')..writeAsBytesSync([1, 2, 3]),
    );
    final r = await take();
    expect((r.sources.length, r.changed.length), (0, 1));
    final a = v.allNotes().single.attachments.single;
    expect((a.name, a.size), ('a.webp', 3));
    // Again: known for the same.
    expect((await take()).repeats, 1);
    expect(temp.listSync(), isEmpty);
  });

  test(
    'a PDF of pictures is a comic, a short or a written one is not',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final root = await tempDir();
      final temp = await tempDir();
      await preparePdf(temp);
      await _comic(File('${root.path}/Ворон 1.pdf'), 9);
      await _comic(File('${root.path}/Ворон 2.pdf'), 9, seed: 90);
      await _comic(File('${root.path}/Паспорт.pdf'), 3);
      final f = (await scanFolder(root, look: lookAtPdf))!;
      final c = f.groups.singleWhere((g) => g.kind == FoundKind.chapters);
      expect((c.title, c.items.length, c.fromPdf), ('Ворон', 2, true));
      expect(c.items.first.pages, 9);
      final papers = f.groups.singleWhere((g) => g.kind == FoundKind.files);
      expect(papers.items.single.files.single.name, 'Паспорт.pdf');
      expect(papers.hasPdf, isTrue);

      final (_, v) = await newVault();
      final r = await takeIn(
        v,
        f,
        null,
        temp,
        draw: (pdf, zip, go) => pdfToPages(
          () => PdfDocument.openFile(pdf.path),
          zip,
          temp,
          (f) async => f,
          go,
        ),
      );
      expect(r.failed, isEmpty);
      expect((r.chapters, r.changed.length), (2, 2));
      final t = v.allNotes().firstWhere((n) => n.title == 'Ворон');
      expect(chaptersOf(t).map((c) => c.pages), [9, 9]);
      // The user knows better, both ways.
      final out = papers.takePdfs();
      expect(out.single.title, 'Паспорт');
      c.asFiles();
      expect((c.kind, c.items.length), (FoundKind.files, 2));
    },
  );

  testWidgets('the phone like a file manager: ticks, search, order, back', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    services.phoneOpen = true;
    final root = services.phoneRoot.path;
    await io(tester, () async {
      Directory('$root/Download/Книги').createSync(recursive: true);
      Directory('$root/Music').createSync();
      File('$root/Download/б.txt').writeAsStringSync('1');
      File('$root/Download/а.mp3').writeAsStringSync('12345');
      File('$root/Download/Книги/Письмо.txt').writeAsStringSync('123');
      File('$root/Music/Песня.mp3').writeAsStringSync('12');
    });
    List<File>? got;
    unawaited(
      pickFromPhone(tester.element(find.byType(Scaffold).last))
          .then((l) => got = l),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('dir_Download')));
    await _settle(tester);
    expect(find.text('Загрузки'), findsWidgets);
    double y(String k) => tester.getTopLeft(find.byKey(Key(k))).dy;
    expect(y('dir_Книги') < y('file_а.mp3'), isTrue);
    expect(y('file_а.mp3') < y('file_б.txt'), isTrue);
    await tester.tap(find.byKey(const Key('browseSort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('По названию'));
    await tester.pumpAndSettle();
    expect(y('file_б.txt') < y('file_а.mp3'), isTrue);
    expect(app.settings.views['filesSort'], 'name');
    expect(app.settings.views['filesDown'], isTrue);

    // Kinds, and the tick outlives them and another folder.
    await tester.tap(find.byKey(const Key('browseKind_sound')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('file_б.txt')), findsNothing);
    await tester.tap(find.byKey(const Key('file_а.mp3')));
    await _settle(tester);
    expect(find.textContaining('1 файл'), findsOneWidget);

    await tester.tap(find.byKey(const Key('crumb_0')));
    await _settle(tester);
    // Folders follow the order too: the one with fewer things first.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('browseSort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('По размеру'));
      await tester.pumpAndSettle();
    }
    expect(y('dir_Music') < y('dir_Download'), isTrue);
    final kept = AppSettings.fromJson(app.settings.toJson()).views;
    expect((kept['filesSort'], kept['filesDown']), ('size', false));
    await tester.tap(find.byKey(const Key('browseSearch')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('browseQuery')), 'письмо');
    await tester.pump(const Duration(milliseconds: 400));
    await _until(
      tester,
      () => find.byKey(const Key('file_Письмо.txt')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('tick_Письмо.txt')));
    await _settle(tester);

    // «Назад» leaves the search first, not the screen.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byKey(const Key('browseQuery')), findsNothing);
    // A folder ticked whole, one thing of it taken off.
    await tester.tap(find.byKey(const Key('tick_Music')));
    await _settle(tester);
    // What the folder holds is counted too, not only the files beside it.
    await _until(
      tester,
      () => find
          .textContaining('1 папка и 2 файла: всего ')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.textContaining('всего 3 файла, 10 Б'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dir_Music')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('tick_Песня.mp3')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('phoneTake')));
    await _until(tester, () => got != null);
    expect(
      got!.map((f) => f.uri.pathSegments.last),
      unorderedEquals(['а.mp3', 'Письмо.txt']),
    );
    await _close(tester);
    expect(app.vault.all, isEmpty);
  });

  testWidgets('the folder of the computer: taken files leave it, others stay', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    Future<void> put(String name, String folder, List<int> b) async {
      final d = Directory(
        '${services.root.path}/from_computer/${'$folder$name'.hashCode}',
      )..createSync(recursive: true);
      File('${d.path}/about.json').writeAsStringSync(
        jsonEncode({'name': name, 'size': b.length, 'folder': folder}),
      );
      File('${d.path}/$name').writeAsBytesSync(b);
    }

    await io(tester, () async {
      await put('Кит 1.zip', 'Манга/Кит', _zip(3, 1));
      await put('Кит 2.zip', 'Манга/Кит', _zip(3, 2));
      await put('Письмо.txt', '', [1, 2, 3]);
    });
    await _open(tester, const PcFilesScreen());
    await _until(
      tester,
      () => find.byKey(const Key('dir_Манга')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('file_Письмо.txt')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dir_Манга')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('tick_Кит')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pcSort')));
    await _until(
      tester,
      () => find.byKey(const Key('phoneGo')).evaluate().isNotEmpty,
    );
    // Changed their mind: everything waits where it was.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(PcLink.instance.incoming, hasLength(3));
    await tester.tap(find.byKey(const Key('pcSort')));
    await _until(
      tester,
      () => find.byKey(const Key('phoneGo')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('phoneGo')));
    await _until(
      tester,
      () => BackgroundWork.instance.tasks.any((t) => !t.running),
    );
    await _settle(tester);
    expect(PcLink.instance.incoming.single.name, 'Письмо.txt');
    expect(chaptersOf(app.vault.allNotes().single), hasLength(2));
    // The emptied folder is left by itself.
    expect(find.byKey(const Key('file_Письмо.txt')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('«Манга» for files of the computer, given up: they are there', (
    tester,
  ) async {
    final (_, services) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () async {
      final d = Directory('${services.root.path}/from_computer/abcdef')
        ..createSync(recursive: true);
      final b = _zip(3, 1);
      File(
        '${d.path}/about.json',
      ).writeAsStringSync(jsonEncode({'name': 'Кит 1.zip', 'size': b.length}));
      File('${d.path}/Кит 1.zip').writeAsBytesSync(b);
      await PcLink.instance.look(services);
    });
    final f = PcLink.instance.incoming.single;
    unawaited(
      receiveShared(
        tester.element(find.byType(Scaffold).last),
        ReceivedFromPc.of([f]),
      ),
    );
    await _until(
      tester,
      () => find.byKey(const Key('shareManga')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('shareManga')));
    await _until(
      tester,
      () => find.byKey(const Key('phoneGo')).evaluate().isNotEmpty,
    );
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byKey(const Key('phoneGo')), findsNothing);
    expect(f.file.existsSync(), isTrue);
    await _close(tester);
  });

  testWidgets('a PDF of a note is read as a comic and stays', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final f = File('${(await tempDir()).path}/Ворон 2.pdf');
      await _comic(f, 4);
      final n = await app.vault.createNode(NodeType.note, null, title: 'Файлы');
      final got = await app.vault.importFile(f);
      await app.vault.attachAll(n, [
        Attachment(
          id: got.id,
          kind: AttachmentKind.file,
          name: 'Ворон 2.pdf',
          size: got.size,
          createdAt: app.vault.clock(),
        ),
      ]);
      return n;
    });
    await _open(
      tester,
      PdfReader(nodeId: n.id, attachmentId: n.attachments.single.id),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pdfMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Читать как комикс или мангу'));
    await _settle(tester);
    expect(find.text('Ворон'), findsOneWidget);
    await tester.tap(find.text('ДАЛЬШЕ'));
    await _until(
      tester,
      () => BackgroundWork.instance.tasks.any((t) => !t.running),
    );
    final task = BackgroundWork.instance.tasks.single;
    expect(task.result, 'добавлено: 1 глава');
    final t = app.vault.allNotes().firstWhere((x) => x.title == 'Ворон');
    expect(chaptersOf(t).single.number, '2');
    expect(chaptersOf(t).single.pages, 4);
    expect(app.vault.get(n.id)!.attachments, hasLength(1));
    task.action!(tester.element(find.byType(Scaffold).last));
    await _settle(tester);
    expect(find.byType(MangaReader), findsOneWidget);
    await _close(tester);
  });

  testWidgets('shared comics: two of an author go into the author\'s folder', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final files = <(File, String)>[];
    await io(tester, () async {
      for (final (i, name) in const [
        '[Kano] Red Hill',
        '[Kano] Blue Pond',
        '[Tori] Old Ship',
      ].indexed) {
        final f = File('${services.root.path}/in_$i.zip')
          ..writeAsBytesSync(_zip(3, i + 1));
        files.add((f, '$name.zip'));
      }
    });
    await _open(tester, PhoneFolderScreen(parentId: null, files: files));
    await _until(
      tester,
      () => find.byKey(const Key('phoneByAuthor')).evaluate().isNotEmpty,
    );
    expect(find.text('Kano (2) → новая папка'), findsOneWidget);
    await tester.tap(find.byKey(const Key('phoneGo')));
    await _until(
      tester,
      () => BackgroundWork.instance.tasks.any((t) => !t.running),
    );
    await _settle(tester);
    final v = app.vault;
    expect(
      {
        for (final n in v.allNotes())
          n.title: v.get(n.parentId)?.title ?? 'Главная',
      },
      {'Red Hill': 'Kano', 'Blue Pond': 'Kano', 'Old Ship': 'Главная'},
    );
    await _close(tester);
  });

  testWidgets('comics of the phone go to the author, no empty folder is left', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final given = <(File, String)>[];
    late Node far;
    await io(tester, () async {
      final top = await app.vault.createFolder(null, 'Полка');
      far = await app.vault.createFolder(top.id, 'Kano');
      final f = File('${services.root.path}/in.zip')
        ..writeAsBytesSync(_zip(3, 1));
      given.add((f, '[Kano] Red Hill.zip'));
    });
    await _open(
      tester,
      PhoneFolderScreen(parentId: null, given: given, givenName: 'Новое'),
    );
    await _until(
      tester,
      () => find.byKey(const Key('phoneByAuthor')).evaluate().isNotEmpty,
    );
    expect(find.text('Kano (1) → Полка › Kano'), findsOneWidget);
    if (find.byKey(const Key('phoneOwn')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('phoneOwn')));
      await _settle(tester);
    }
    await tester.tap(find.byKey(const Key('phoneGo')));
    await _until(
      tester,
      () => BackgroundWork.instance.tasks.any((t) => !t.running),
    );
    await _settle(tester);
    final v = app.vault;
    expect(v.allNotes().single.parentId, far.id);
    expect(
      {
        for (final n in v.all)
          if (n.isFolder) n.title,
      },
      {'Полка', 'Kano'},
    );
    await _close(tester);
  });
}
