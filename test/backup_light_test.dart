import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/backup_check.dart';
import 'package:notty/data/copy_parts.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';
import 'package:notty/ui/copy_choice.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/backups_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<Attachment> _file(
  Vault v,
  Node n,
  AttachmentKind kind,
  String name,
  List<int> bytes,
) async => v.addFileAttachment(
  n,
  File('${(await tempDir()).path}/$name')..writeAsBytesSync(bytes),
  kind: kind,
  name: name,
);

void main() {
  test('a copy without videos: smaller, and they stay on this phone', () async {
    final (store, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Бой');
    final photo = await _file(v, n, AttachmentKind.image, 'p.jpg', [1, 2]);
    final clip = await _file(
      v,
      n,
      AttachmentKind.video,
      'бой.mp4',
      List.filled(300000, 7),
    );
    final binned = await _file(v, n, AttachmentKind.video, 'b.mp4', [9]);
    await v.trashAttachment(n, binned.id);
    await v.flush();
    expect(v.filesOf({CopyPart.videos}), {clip.id, binned.id});

    final dir = await tempDir();
    final light = File('${dir.path}/light.zip');
    await store.exportBackup(
      light,
      without: v.filesOf({CopyPart.videos}),
      skipped: {CopyPart.videos},
    );
    expect(light.lengthSync(), lessThan(100000));
    expect(
      await store.backupSize(without: v.filesOf({CopyPart.videos})),
      lessThan(await store.backupSize() - 300000),
    );
    final r = await checkBackup(light, key: v.rawKey);
    expect((r.ok, r.notes, r.files), (true, 1, 1));
    expect(r.without, {CopyPart.videos: 2});

    // Something changed since; the copy brings the notes back, and the
    // videos it speaks of are still those of this phone.
    n.title = 'Испорчено';
    await v.save(n);
    await v.flush();
    await store.importBackup(light, 'master', mine: v.rawKey);
    final back = await reopen(store);
    expect(back.get(n.id)!.title, 'Бой');
    expect(await back.readAttachment(photo.id), [1, 2]);
    expect((await back.readAttachment(clip.id)).length, 300000);
    expect(File('${store.root.path}/copy.json').existsSync(), isFalse);

    // On another phone they are simply not there; its own are not mixed in.
    final (other, ov) = await newVault();
    await other.importBackup(light, 'master', mine: ov.rawKey);
    final there = await reopen(other);
    expect(await there.readAttachment(photo.id), [1, 2]);
    expect(other.attachmentFile(clip.id).existsSync(), isFalse);
  });

  test('a check finds what does not open and what is not there', () async {
    final (store, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'А');
    final good = await _file(v, n, AttachmentKind.image, 'цел.jpg', [1]);
    final bad = await _file(
      v,
      n,
      AttachmentKind.audio,
      'битый.mp3',
      List.filled(5000, 3),
    );
    final lost = await _file(v, n, AttachmentKind.file, 'нет.pdf', [4]);
    await v.flush();
    final dir = await tempDir();
    final zip = File('${dir.path}/a.zip');
    await store.exportBackup(zip);
    expect((await checkBackup(zip, key: v.rawKey)).ok, isTrue);
    expect((await checkBackup(zip, password: 'master')).files, 3);
    await expectLater(
      checkBackup(zip, password: 'не тот'),
      throwsA(isA<WrongPasswordException>()),
    );
    final (_, other) = await newVault();
    await expectLater(
      checkBackup(zip, key: other.rawKey),
      throwsA(isA<WrongPasswordException>()),
    );

    final f = store.attachmentFile(bad.id);
    final b = f.readAsBytesSync();
    b[b.length ~/ 2] ^= 1;
    f.writeAsBytesSync(b);
    store.attachmentFile(lost.id).deleteSync();
    final zip2 = File('${dir.path}/b.zip');
    await store.exportBackup(zip2);
    final parts = <double>[];
    final r = await checkBackup(
      zip2,
      key: v.rawKey,
      onPart: (x) {
        parts.add(x);
        return true;
      },
    );
    expect(r.ok, isFalse);
    expect(r.badFiles, ['битый.mp3']);
    expect(r.lost, ['нет.pdf']);
    expect(r.files, 1);
    expect(good.name, isNot(isIn(r.lost)));
    expect(parts.last, inInclusiveRange(0.5, 1));
    expect(copyReportText(r), contains('битый.mp3'));

    // Cut off while being sent.
    final all = zip.readAsBytesSync();
    final cut = File('${dir.path}/c.zip')
      ..writeAsBytesSync(all.sublist(0, all.length ~/ 2));
    await expectLater(
      checkBackup(cut, key: v.rawKey),
      throwsA(isA<CorruptDataException>()),
    );
    await expectLater(
      checkBackup(zip, key: v.rawKey, onPart: (_) => false),
      throwsA(isA<FileStoppedException>()),
    );
  });

  test('a note spoiled long ago does not stop the copies', () async {
    final dir = await tempDir();
    final app = AppState(FakeServices(dir), iterations: testIterations);
    await app.init(root: dir);
    await app.setup('pw');
    final n = await app.vault.createNode(NodeType.note, null, title: 'А');
    await app.vault.createNode(NodeType.note, null, title: 'Б');
    await app.vault.flush();
    while (app.backupRunning) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final f = File('${app.store.nodesDir.path}/${n.id}.bin')
      ..writeAsBytesSync([1, 2, 3]);
    // Spoiled just now: the older copies are kept, no half copy is left.
    expect(await app.maybeAutoBackup(force: true), isNull);
    expect(
      Directory('${dir.path}/backups').listSync().map((e) => e.path),
      everyElement(endsWith('.zip')),
    );
    await app.lock();
    await app.unlock('pw');
    expect(f.existsSync(), isTrue);
    expect(app.vault.broken, hasLength(1));
    while (app.backupRunning) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await app.maybeAutoBackup(force: true), isNotNull);
    expect(app.lastBackupError, isNull);
    await app.lock();
  });

  test('settings remember what is copied, the old switch too', () {
    const s = AppSettings();
    const heavy = {CopyPart.videos, CopyPart.chapters};
    AppSettings again(AppSettings s) => AppSettings.fromJson(s.toJson());
    expect((s.autoCopySkip, s.copySkip.length), (heavy, 0));
    expect(again(s).autoCopySkip, heavy);
    expect(again(s.copyWith(autoCopySkip: {})).autoCopySkip, isEmpty);
    expect(again(s.copyWith(copySkip: {CopyPart.photos})).copySkip, {
      CopyPart.photos,
    });
    expect(
      AppSettings.fromJson({'autoBackupVideo': true}).autoCopySkip,
      isEmpty,
    );
    expect(
      AppSettings.fromJson({'autoBackupVideo': false}).autoCopySkip,
      heavy,
    );
  });

  test(
    'only the notes: small, whole, and the files stay on this phone',
    () async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null, title: 'Рассказ');
      n.text = 'Текст';
      final all = [
        await _file(v, n, AttachmentKind.image, 'p.jpg', List.filled(90000, 1)),
        await _file(v, n, AttachmentKind.audio, 'a.mp3', List.filled(90000, 2)),
        await _file(v, n, AttachmentKind.file, 'b.epub', List.filled(90000, 3)),
      ];
      await v.save(n);
      await v.flush();
      final skip = {...CopyPart.values};
      final zip = File('${(await tempDir()).path}/n.zip');
      await store.exportBackup(zip, without: v.filesOf(skip), skipped: skip);
      expect(zip.lengthSync(), lessThan(30000));
      final r = await checkBackup(zip, key: v.rawKey);
      expect((r.ok, r.notes, r.files), (true, 1, 0));
      expect(r.without[CopyPart.sounds], 1);
      expect(copyReportText(r), contains('только записи, без вложений'));
      n.text = 'Испорчено';
      await v.save(n);
      await v.flush();
      await store.importBackup(zip, 'master', mine: v.rawKey);
      final back = await reopen(store);
      expect(back.get(n.id)!.text, 'Текст');
      for (final a in all) {
        expect(await back.readAttachment(a.id), hasLength(90000));
      }
      expect(
        copyWords({CopyPart.photos, CopyPart.videos, CopyPart.files}),
        'Всё, кроме фото, видео и файлов',
      );
    },
  );

  testWidgets('parts of a copy are chosen with their sizes', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await io(t, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'Бой');
      await _file(app.vault, n, AttachmentKind.image, 'p.jpg', [1]);
      await _file(
        app.vault,
        n,
        AttachmentKind.video,
        'a.mp4',
        List.filled(300000, 1),
      );
      return n;
    });
    Set<CopyPart>? got;
    unawaited(
      chooseCopyParts(
        t.element(find.byType(Scaffold).last),
        skip: {},
        title: 'Что',
        ok: 'ОК',
      ).then((v) => got = v),
    );
    await pumpUntil(t, find.byKey(const Key('copyPartsOk')));
    await t.pumpAndSettle();
    expect(find.textContaining('1 шт.'), findsNWidgets(2));
    expect(find.textContaining('останется только'), findsNothing);
    await t.tap(find.byKey(const Key('copyNotes')));
    await t.pumpAndSettle();
    expect(find.textContaining('останется только'), findsOneWidget);
    await t.tap(find.byKey(const Key('copyPart_photos')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('copyPartsOk')));
    await t.tap(find.byKey(const Key('copyPartsOk')));
    await t.pumpAndSettle();
    expect(got, {...CopyPart.values}..remove(CopyPart.photos));
  });

  testWidgets('own copies: checked on the phone; no room is said at once', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'Бой');
      await _file(app.vault, n, AttachmentKind.video, 'a.mp4', [1, 2, 3]);
      return n;
    });
    final f = await tester.runAsync(() => app.maybeAutoBackup(force: true));
    expect(f, isNotNull);
    expect(app.lastBackupError, isNull);
    services.free = 1000;
    final no = await tester.runAsync(() => app.maybeAutoBackup(force: true));
    expect(no, isNull);
    expect(app.lastBackupError, contains('мало места'));
    await tester.pumpAndSettle();

    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).last),
        MaterialPageRoute<void>(builder: (_) => const BackupsScreen()),
      ),
    );
    await pumpUntil(tester, find.byKey(const Key('copy_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('copy_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('copy_check')));
    await pumpUntil(tester, find.byKey(const Key('copyReport')));
    await tester.pumpAndSettle();
    expect(find.text('Копия в порядке'), findsOneWidget);
    expect(
      find.textContaining('всё, кроме видео и глав манги'),
      findsOneWidget,
    );
    expect(find.text('Проверяю копию'), findsNothing);
  });

  test('parts never touched: seen before, scored or marked are not', () {
    final t = Node(id: 't', type: NodeType.note)
      ..data['template'] = 'title'
      ..titleParts = [
        TitlePart(id: 'seen', count: 3),
        TitlePart(id: 'begun', count: 3),
        TitlePart(id: 'none', count: 3),
        TitlePart(id: 'scored', count: 3, rating: 7),
        TitlePart(id: 'noted', count: 3, note: 'жду'),
        TitlePart(id: 'soon', soon: true),
      ];
    markWatched(t, 1, 4);
    expect(untouchedParts(t).map((p) => p.id), ['none']);
    // Watched the time before last, not this time.
    t.diary = [...t.diary, const DiaryEntry('2020-01-01', 7, 9)];
    expect(untouchedParts(t), isEmpty);
  });

  testWidgets('only the watched seasons are left, and brought back', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final t = await io(tester, () async {
      final t = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Длинное',
        template: 'title',
      );
      t.titleParts = [
        TitlePart(id: 'a', count: 2),
        TitlePart(id: 'b', count: 2, src: 'anime:7'),
        TitlePart(id: 'c', count: 1, kind: 'Фильм'),
        TitlePart(id: 'd', soon: true),
      ];
      markWatched(t, 1, 2);
      await app.vault.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert).last);
    await tester.pumpAndSettle();
    await tapInMenu(tester, 'menu_keepWatched');
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unwatched_a')), findsNothing);
    bool? on(String id) =>
        tester.widget<CheckboxListTile>(find.byKey(Key('unwatched_$id'))).value;
    expect((on('b'), on('c'), on('d')), (true, true, false));
    await tester.tap(find.byKey(const Key('unwatched_c')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('keepWatchedOk')));
    await pumpIo(tester, rounds: 20);
    expect(t.titleParts.map((p) => p.id), ['a', 'c', 'd']);
    await tester.tap(find.text('ВЕРНУТЬ'));
    await pumpIo(tester, rounds: 20);
    expect(t.titleParts.map((p) => p.id), ['a', 'b', 'c', 'd']);
    expect(watchedIn(t, 1, 2), 2);
  });

  test('a store given nothing to leave out makes a full copy', () async {
    final (store, v) = await newVault();
    await v.flush();
    final zip = File('${(await tempDir()).path}/f.zip');
    await VaultStore(store.root).exportBackup(zip);
    expect((await checkBackup(zip, key: v.rawKey)).without, isEmpty);
  });
}
