import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/files/archive_screen.dart';
import 'package:notty/ui/files/guest_screen.dart';
import 'package:notty/ui/files/table_screen.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/video_view.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t, rounds: 25);
  await t.pump(const Duration(milliseconds: 500));
  await pumpIo(t);
  await t.pump(const Duration(milliseconds: 500));
}

List<int> _zip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((n, b) => a.addFile(ArchiveFile(n, b.length, b)));
  return ZipEncoder().encode(a);
}

BuildContext _top(WidgetTester t) => t.element(find.byType(Scaffold).last);

Future<File> _file(WidgetTester t, String name, List<int> bytes) => io(
  t,
  () async => File('${(await tempDir()).path}/$name')..writeAsBytesSync(bytes),
);

Future<void> _view(WidgetTester t, File f, String name) async {
  unawaited(
    receiveShared(
      _top(t),
      SharedData(
        files: [SharedFile(f.path, name, 'application/octet-stream')],
        view: true,
      ),
    ),
  );
  await _settle(t);
}

int _blobs(AppState app) => app.vault.store.filesDir.existsSync()
    ? app.vault.store.filesDir.listSync().length
    : 0;

void main() {
  testWidgets('a book opened from the phone is read, then kept if wanted', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final text = utf8.encode('Глава 1\n\nКит плывёт.\n\nГлава 2\n\nЁж идёт.');
    var f = await _file(t, 'kit.txt', text);
    await _view(t, f, 'Кит.txt');
    expect(find.byType(ReaderScreen), findsOneWidget);
    Navigator.of(_top(t)).pop();
    await _settle(t);
    // Left: nothing of it stays.
    expect(app.vault.allNotes(), isEmpty);
    Navigator.of(_top(t)).pop();
    await _settle(t);
    expect(app.vault.allNotes(), isEmpty);
    expect(_blobs(app), 0);
    expect(f.existsSync(), isFalse, reason: 'the copy for the app goes too');

    f = await _file(t, 'kit.txt', text);
    await _view(t, f, 'Кит.txt');
    Navigator.of(_top(t)).pop();
    await _settle(t);
    await t.tap(find.byKey(const Key('guestKeep')));
    await _settle(t);
    await t.tap(find.text('СЮДА'));
    await _settle(t);
    final n = app.vault.allNotes().single;
    expect(isStory(n), isTrue);
    expect(n.sections, hasLength(2));
    expect(find.byType(GuestScreen), findsNothing);
  });

  testWidgets('a comic opened from the phone is in the reader at once', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final page = await io(
      t,
      () async => (await writeImage(
        '${(await tempDir()).path}/p.bmp',
        0x208040,
      )).readAsBytes(),
    );
    final f = await _file(
      t,
      'k.cbz',
      _zip({for (var i = 1; i < 4; i++) '$i.bmp': page}),
    );
    await _view(t, f, 'Кит 1.cbz');
    for (
      var i = 0;
      i < 20 && find.text('Открываю…').evaluate().isNotEmpty;
      i++
    ) {
      await _settle(t);
    }
    await _settle(t);
    expect(find.byType(MangaReader), findsOneWidget);
    expect(app.vault.allNotes(), isEmpty);
    Navigator.of(_top(t)).pop();
    await _settle(t);
    await t.tap(find.byKey(const Key('guestKeep')));
    await _settle(t);
    await t.tap(find.text('СЮДА'));
    await _settle(t);
    final n = app.vault.allNotes().single;
    expect(n.title, 'Кит');
    expect(chaptersOf(n).single.pages, 3);
    expect(_blobs(app), greaterThan(0));
  });

  testWidgets('an archive of a note: folders, a look, files taken out', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final f = await _file(
      t,
      'a.zip',
      _zip({
        'док/счёт.csv': utf8.encode('Кто;Сколько\nКит;5\nЁж;7'),
        'док/б.txt': utf8.encode('слова'),
        'в.dat': [1, 2, 3],
      }),
    );
    final n = await io(t, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'Дела');
      await app.vault.addFileAttachment(n, f, kind: AttachmentKind.file);
      return n;
    });
    unawaited(openOther(_top(t), n.attachments.single, node: n));
    await _settle(t);
    expect(find.byType(ArchiveScreen), findsOneWidget);
    expect(find.text('2 файла'), findsOneWidget);
    await t.tap(find.byKey(const Key('boxDir_док')));
    await t.pumpAndSettle();
    await t.tap(find.text('счёт.csv'));
    await _settle(t);
    expect(find.byType(TableScreen), findsOneWidget);
    expect(find.text('Кит'), findsOneWidget);
    // Found rows only, and a row as a card.
    await t.tap(find.byKey(const Key('tableSearch')));
    await t.pump();
    await t.enterText(find.byKey(const Key('tableWords')), 'ёж');
    await t.pump();
    expect(find.text('Кит'), findsNothing);
    await t.tap(find.byKey(const Key('tableRow_2')));
    await t.pumpAndSettle();
    expect(find.text('Строка 3'), findsOneWidget);
    expect(find.text('Сколько'), findsWidgets);
    for (var i = 0; i < 3; i++) {
      Navigator.of(_top(t)).pop();
      await _settle(t);
    }
    expect(find.byType(ArchiveScreen), findsOneWidget);
    // Those of the open folder.
    await t.tap(find.byKey(const Key('boxAll')));
    await t.pump();
    await t.tap(find.text('Достать 2 файла'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('boxHere')));
    await _settle(t);
    expect(n.attachments.map((a) => a.name), ['a.zip', 'счёт.csv', 'б.txt']);
    expect(find.byKey(const Key('boxTake')), findsNothing);
  });

  testWidgets('words of the video by its name; a phrase leads to its place', (
    t,
  ) async {
    final fake = FakeVideo();
    VideoPlayerPlatform.instance = fake;
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = await io(t, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'В');
      final d = await tempDir();
      final v = File('${d.path}/Серия 1.mp4')..writeAsBytesSync([1]);
      final s = File('${d.path}/Серия 1.srt')
        ..writeAsStringSync(
          '1\n00:00:00,000 --> 00:00:03,000\nКит плывёт\n\n'
          '2\n00:00:05,000 --> 00:00:06,000\nЁж идёт\n',
        );
      await app.vault.addFileAttachment(n, v, kind: AttachmentKind.video);
      await app.vault.addFileAttachment(n, s, kind: AttachmentKind.file);
      return n;
    });
    unawaited(
      Navigator.push(
        _top(t),
        MaterialPageRoute<void>(
          builder: (_) =>
              VideoViewer(node: n, videos: [n.attachments.first], initial: 0),
        ),
      ),
    );
    Future<void> some() async {
      for (var i = 0; i < 5; i++) {
        await pumpIo(t);
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await some();
    expect(find.byKey(const Key('videoSaid')), findsOneWidget);
    expect(find.text('Кит плывёт'), findsOneWidget);
    await t.tap(find.byKey(const Key('videoMore')));
    await some();
    await t.tap(find.byKey(const Key('videoSubs')));
    await some();
    await t.enterText(find.byKey(const Key('subsWords')), 'ёж');
    await some();
    await t.tap(find.byKey(const Key('subsCue_5000')));
    await some();
    expect(fake.seeks.last, const Duration(seconds: 5));
    await t.tap(find.byKey(const Key('videoMore')));
    await some();
    await t.tap(find.byKey(const Key('videoSubs')));
    await some();
    await t.tap(find.byKey(const Key('subsOff')));
    await some();
    Navigator.of(_top(t)).pop();
    await some();
    expect(find.byKey(const Key('videoSaid')), findsNothing);
    Navigator.of(_top(t)).pop();
    await some();
  });
}
