import 'package:notty/ui/ages/age_mark.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/ages/age_gate.dart';
import 'package:notty/ui/ages/ages_screen.dart';
import 'package:notty/ui/ages/prove.dart';
import 'package:notty/ui/ages/unsure_screen.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/media_gallery.dart';

import 'age_fakes.dart';
import 'fakes.dart';
import 'helpers.dart';

void main() {
  late AppState app;
  late FakeServices s;
  late Vault v;
  late Node n;
  late List<Attachment> files;

  BuildContext at(WidgetTester t) => t.element(find.byType(Scaffold).last);
  Future<void> open(WidgetTester t, Widget w) async {
    unawaited(
      Navigator.of(at(t)).push(MaterialPageRoute<void>(builder: (_) => w)),
    );
    await t.pump();
    await pumpIo(t, rounds: 6);
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> tap(WidgetTester t, String key) async {
    final f = find.byKey(Key(key));
    if (f.hitTestable().evaluate().isEmpty) await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await pumpIo(t, rounds: 6);
    await t.pump(const Duration(milliseconds: 400));
  }

  /// Six pictures of a note: ordinary, 16+, 18+, two in doubt, unseen.
  Future<void> start(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    (app, s) = await startApp(t);
    await setupVault(t);
    v = app.vault;
    files = await io(t, () async {
      final dir = await tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Кит');
      return [
        for (var i = 0; i < 6; i++)
          await v.addFileAttachment(
            n,
            await writeImage('${dir.path}/$i.png', 0x204060 + i * 9000),
            kind: AttachmentKind.image,
            name: 'p$i',
          ),
      ];
    });
    await io(t, () async {
      v.media.ages.addAll({
        files[0].id: const AgeMark(Age.ordinary, AgeBy.sure, full: true),
        files[1].id: const AgeMark(Age.teen, AgeBy.sure, full: true),
        files[2].id: const AgeMark(Age.adult, AgeBy.sure, full: true),
        files[3].id: const AgeMark(Age.ordinary, AgeBy.unsure, full: true),
        files[4].id: const AgeMark(Age.teen, AgeBy.unsure, full: true),
      });
      await v.saveMedia();
    });
    await pumpIo(t, rounds: 4);
  }

  Set<String> shown() => {for (final x in allMedia(v)) x.$2.id};

  testWidgets('three ticks: kept, at least one stays', (t) async {
    await start(t);
    await open(t, const AgesScreen());
    expect(shown(), hasLength(6));
    await tap(t, 'agesShow_adult');
    expect(shown(), {files[0].id, files[1].id});
    await tap(t, 'agesShow_teen');
    expect(shown(), {files[0].id});
    await tap(t, 'agesShow_ordinary');
    expect(v.agesShown, {Age.ordinary});
    expect(v.settings.views[Vault.agesKey], ['ordinary']);
    await tap(t, 'agesShow_adult');
    expect(shown(), containsAll([files[0].id, files[2].id]));
    expect(shown(), isNot(contains(files[1].id)));
  });

  testWidgets('«Показать другому»: back only for the owner', (t) async {
    await start(t);
    await open(t, const AgesScreen());
    await tap(t, 'agesLend');
    expect(find.byType(AgesScreen), findsNothing);
    expect(v.agesShown, {Age.ordinary});
    await open(t, const AgesScreen());
    // Nothing but the way back: no ticks, no counts.
    expect(find.byKey(const Key('agesShow_adult')), findsNothing);
    expect(find.byKey(const Key('agesUnsure')), findsNothing);
    s.bioAvailable = true;
    s.bioSucceeds = false;
    await tap(t, 'agesBack');
    // The finger did not do: the password is asked for, a wrong one no use.
    await t.enterText(find.byType(TextField).last, 'nope');
    await t.tap(find.text('ДАЛЬШЕ'));
    await pumpIo(t, rounds: 20);
    expect(v.agesShown, {Age.ordinary});
    await t.enterText(find.byType(TextField).last, 'master');
    await t.tap(find.text('ДАЛЬШЕ'));
    for (var i = 0; i < 40 && agesLent(v); i++) {
      await pumpIo(t, rounds: 4);
    }
    expect(v.agesShown, {...Age.values});
    expect(agesLent(v), isFalse);
  });

  testWidgets('«Показать другому» by a finger', (t) async {
    await start(t);
    await open(t, const AgesScreen());
    await tap(t, 'agesLend');
    s
      ..bioAvailable = true
      ..bioSucceeds = true;
    await open(t, const AgesScreen());
    await tap(t, 'agesBack');
    expect(v.agesShown, {...Age.values});
  });

  testWidgets('«Не уверен»: seen whatever is on, marked together, undone', (
    t,
  ) async {
    await start(t);
    app.keepViews({
      Vault.agesKey: ['ordinary'],
    });
    await open(t, const UnsureScreen());
    expect(find.byType(AgeCover), findsNothing);
    await tap(t, 'unsureAll');
    expect(find.text('Выбрано 2'), findsOneWidget);
    await tap(t, 'unsure_teen');
    for (final i in [3, 4]) {
      expect(v.media.ages[files[i].id]!.by, AgeBy.own);
      expect(v.media.ages[files[i].id]!.age, Age.teen);
    }
    expect(find.text('Разбирать нечего'), findsOneWidget);
    // Under load the write before the toast takes longer.
    await pumpUntil(t, find.text('ОТМЕНИТЬ'));
    await t.tap(find.text('ОТМЕНИТЬ'));
    await pumpIo(t, rounds: 6);
    expect(v.media.ages[files[3].id]!.by, AgeBy.unsure);
  });

  testWidgets('the viewer skips what is left out', (t) async {
    await start(t);
    app.keepViews({
      Vault.agesKey: ['ordinary', 'adult'],
    });
    await open(t, ImageViewer(node: n, images: files, initial: 2));
    // 0, 2 (18+), 3 and 4 in doubt, 5 unseen: only the 16+ one is gone.
    expect(find.textContaining('2 / 5'), findsOneWidget);
    await tap(t, 'viewerMore');
    await tap(t, 'viewerAge');
    await tap(t, 'age_teen');
    expect(v.media.ages[files[2].id]!.age, Age.teen);
    expect(v.media.ages[files[2].id]!.by, AgeBy.own);
  });

  testWidgets('looked out by age in the gallery, marked there', (t) async {
    await start(t);
    await open(t, const GalleryHome());
    expect(find.text('16+'), findsOneWidget);
    expect(find.text('18+'), findsOneWidget);
    expect(find.text('?'), findsNWidgets(2));
    int tiles() => find.byType(EncryptedImage).evaluate().length;
    expect(tiles(), 6);
    await tap(t, 'ageChip');
    await tap(t, 'ageOnly_unsure');
    expect(tiles(), 2);
    await tap(t, 'ageChip');
    await tap(t, 'ageOnly_ordinary');
    expect(tiles(), 1);
    // Seen to be something else: marked, and gone from here.
    await io(t, () => v.setAge([files[0].id], Age.adult));
    await pumpIo(t, rounds: 4);
    expect(tiles(), 0);
    await tap(t, 'ageChip');
    await tap(t, 'ageOnly_any');
    expect(find.text('18+'), findsNWidgets(2));
    // The words may be switched off.
    app.keepView('agesBadge', false);
    await pumpIo(t, rounds: 4);
    expect(find.text('18+'), findsNothing);
  });

  testWidgets('looked out by age inside a note', (t) async {
    await start(t);
    openGalleryScreen(at(t), v.get(n.id)!);
    await pumpIo(t, rounds: 8);
    await t.pump(const Duration(milliseconds: 400));
    int tiles() => find.byType(EncryptedImage).evaluate().length;
    expect(tiles(), 6);
    expect(find.byKey(const Key('mediaOrder')), findsOneWidget);
    await tap(t, 'ageChip');
    await tap(t, 'ageOnly_teen');
    expect(tiles(), 1);
    expect(find.byKey(const Key('mediaOrder')), findsNothing);
  });

  testWidgets('looked out by age in a folder', (t) async {
    await start(t);
    late Node calm;
    await io(t, () async {
      calm = await v.createNode(NodeType.note, null, title: 'Слова');
    });
    await pumpIo(t, rounds: 4);
    // A word on the note: something in it is 18+.
    expect(find.text('18+'), findsOneWidget);
    await t.tap(find.byKey(const Key('filter')).first);
    await pumpIo(t, rounds: 4);
    await t.pump(const Duration(milliseconds: 400));
    await tap(t, 'folderAge_ordinary');
    await tap(t, 'filterDone');
    expect(find.text('Слова'), findsWidgets);
    expect(find.text('Кит'), findsNothing);
    expect(calm.isTrashed, isFalse);
  });

  testWidgets('a picture left out is a plain field in a note', (t) async {
    await start(t);
    app.keepViews({
      Vault.agesKey: ['adult'],
    });
    await open(
      t,
      Scaffold(body: EncryptedImage(attachmentId: files[0].id, height: 90)),
    );
    expect(find.byType(AgeCover), findsOneWidget);
  });

  testWidgets('a note left out does not open by a link', (t) async {
    await start(t);
    await io(t, () => v.setAgeOfNotes([n.id], Age.adult));
    app.keepViews({
      Vault.agesKey: ['ordinary'],
    });
    await pumpIo(t, rounds: 4);
    expect(find.text('Кит'), findsNothing);
    unawaited(openNode(at(t), v.get(n.id)!));
    await pumpIo(t, rounds: 6);
    expect(find.text('Сейчас не показывается'), findsOneWidget);
  });

  testWidgets('deleting a folder tells of what is not seen, uncounted', (
    t,
  ) async {
    await start(t);
    late Node f;
    await io(t, () async {
      f = await v.createFolder(null, 'Полка');
      await v.move([n.id], f.id);
    });
    app.keepViews({
      Vault.agesKey: ['ordinary'],
    });
    await pumpIo(t, rounds: 4);
    unawaited(deleteItems(at(t), [f.id]));
    await pumpIo(t, rounds: 6);
    expect(
      find.textContaining('То, что внутри сейчас не показано, удалится тоже'),
      findsOneWidget,
    );
    await t.tap(find.text('ОТМЕНА'));
    await t.pumpAndSettle();
    expect(v.get(f.id)!.isTrashed, isFalse);
  });

  testWidgets('a folder with a password by a finger, when allowed', (t) async {
    await start(t);
    late Node f;
    await io(t, () async {
      f = await v.createFolder(null, 'Своё');
    });
    var ready = false;
    unawaited(v.setFolderPassword(f.id, 'abcd').then((_) => ready = true));
    while (!ready) {
      await pumpIo(t, rounds: 2);
    }
    v.unlockedFolders.clear();
    s
      ..bioAvailable = true
      ..bioSucceeds = true;
    await open(t, const AskAtScreen());
    await tap(t, 'askFolders');
    expect(v.settings.views['askFolders'], isTrue);
    unawaited(openNode(at(t), v.get(f.id)!));
    await pumpIo(t, rounds: 8);
    expect(v.unlockedFolders, contains(f.id));
  });

  testWidgets('new pictures are marked by themselves', (t) async {
    await start(t);
    await io(t, useColourNet);
    addTearDown(dropColourNet);
    // The first time only the day is kept: the old waits for the night.
    app.keepView('poke', 1);
    for (var i = 0; i < 40 && v.settings.views['agesSince'] == null; i++) {
      await t.pump(const Duration(seconds: 1));
      await pumpIo(t, rounds: 2);
    }
    expect(v.settings.views['agesSince'], isA<int>());
    final a = await io(t, () async {
      final dir = await tempDir();
      return v.addFileAttachment(
        v.get(n.id)!,
        await writeImage(
          '${dir.path}/new.png',
          ColourNet.teen,
          width: 300,
          height: 300,
        ),
        kind: AttachmentKind.image,
      );
    });
    for (var i = 0; i < 80 && v.media.ages[a.id] == null; i++) {
      await t.pump(const Duration(seconds: 1));
      await pumpIo(t, rounds: 4);
    }
    expect(v.media.ages[a.id]?.age, Age.teen);
    expect(v.media.ages[files[5].id], isNull);
    // The work's own line goes after a while.
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(seconds: 5));
      await pumpIo(t, rounds: 4);
    }
  });

  testWidgets('«Проверить, что внутри» of a note: own marks stay', (t) async {
    await start(t);
    final net = await io(t, useColourNet);
    addTearDown(dropColourNet);
    await io(t, () => v.setAge([files[2].id], Age.teen));
    unawaited(markAgeOfNotes(at(t), [v.get(n.id)!]));
    await pumpIo(t, rounds: 4);
    await t.pump(const Duration(milliseconds: 400));
    await tap(t, 'age_look');
    for (var i = 0; i < 60 && v.media.ages[files[5].id] == null; i++) {
      await t.pump(const Duration(milliseconds: 200));
      await pumpIo(t, rounds: 2);
    }
    expect(v.media.ages[files[5].id], isNotNull);
    expect(v.media.ages[files[2].id]!.by, AgeBy.own);
    expect(v.media.ages[files[1].id]!.age, Age.teen);
    expect(net.looks, greaterThan(0));
    await pumpIo(t, rounds: 6);
    // All is looked at: only anew.
    unawaited(markAgeOfNotes(at(t), [v.get(n.id)!]));
    await pumpIo(t, rounds: 4);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('age_look')), findsNothing);
    expect(find.byKey(const Key('age_again')), findsOneWidget);
    await t.pump(const Duration(seconds: 11));
  });
}
