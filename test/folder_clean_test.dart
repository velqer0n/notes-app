import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/folder_clean.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/folder_clean.dart';

import 'fakes.dart';

void main() {
  late Vault v;
  late Node home, a, star, comic, away;
  late Map<String, Attachment> at;

  Future<void> begin(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(1080, 2600)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, s) = await startApp(t);
    await setupVault(t);
    v = app.vault;
    at = {};
    await io(t, () async {
      home = await v.createFolder(null, 'Кит');
      Future<Node> note(String name, [Node? to]) =>
          v.createNode(NodeType.note, (to ?? home).id, title: name);
      a = await note('Аист');
      star = await note('Любимая');
      comic = await note('Комикс');
      away = await v.createNode(NodeType.note, null, title: 'Другая');
      Future<void> put(
        String key,
        Node n, [
        AttachmentKind kind = AttachmentKind.image,
      ]) async {
        final f = await writeImage(
          '${s.root.path}/$key.png',
          0x100000 + at.length * 9999,
        );
        at[key] = await v.addFileAttachment(n, f, kind: kind, name: '$key.png');
      }

      for (final k in ['cover', 'plain', 'loved', 'shared']) {
        await put(k, a);
      }
      await put('film', a, AttachmentKind.video);
      await put('paper', a, AttachmentKind.file);
      await put('starred', star);
      await put('chapter', comic, AttachmentKind.file);
      star.starred = true;
      await v.save(star);
      a.data['photoId'] = at['cover']!.id;
      await v.save(a);
      away.attachments.add(at['shared']!);
      await v.save(away);
      await v.toggleFavorite(at['loved']!.id);
    });
  }

  Set<String> ids(Iterable<CleanFile> l) => {
    for (final f in l) at.entries.firstWhere((e) => e.value.id == f.$2.id).key,
  };

  testWidgets('what goes and what stays', (t) async {
    await begin(t);
    final p = cleanPlan(v, [home.id]);
    expect(ids([for (final b in p.branches) ...b.files]), {
      'plain',
      'film',
      'shared',
    });
    expect(ids(p.loved), {'loved', 'starred'});
    expect(ids(p.covers), {'cover'});
    expect(p.elsewhere, {at['shared']!.id});
  });

  testWidgets('to the trash and back; a kind may be left', (t) async {
    await begin(t);
    unawaited(
      openFolderClean(t.element(find.byType(Scaffold).first), [home.id]),
    );
    await pumpIo(t, rounds: 20);
    await t.tap(find.byKey(const Key('cleanKind_video')));
    await t.pump();
    await t.tap(find.byKey(const Key('cleanGo')));
    await pumpIo(t, rounds: 20);
    await t.tap(find.text('В КОРЗИНУ'));
    for (var i = 0; i < 60 && v.media.trash.length < 2; i++) {
      await pumpIo(t, rounds: 2);
    }
    await pumpUntil(t, find.text('ВЕРНУТЬ'));
    await t.pump(const Duration(milliseconds: 600));
    Set<String> left() => {
      for (final x in v.get(a.id)!.attachments) x.name.replaceAll('.png', ''),
    };
    expect(left(), {'cover', 'loved', 'film', 'paper'});
    expect(v.get(away.id)!.attachments, hasLength(1));
    await t.tap(find.text('ВЕРНУТЬ'));
    for (var i = 0; i < 60 && v.media.trash.isNotEmpty; i++) {
      await pumpIo(t, rounds: 2);
    }
    expect(left(), {'cover', 'loved', 'film', 'paper', 'plain', 'shared'});
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('at once: the room is free, the note stands', (t) async {
    await begin(t);
    t.element(find.byType(Scaffold).first).app.keepView('cleanAtOnce', true);
    unawaited(
      openFolderClean(t.element(find.byType(Scaffold).first), [home.id]),
    );
    await pumpIo(t, rounds: 20);
    await t.tap(find.byKey(const Key('cleanGo')));
    await pumpIo(t, rounds: 20);
    await t.tap(find.text('УДАЛИТЬ НАСОВСЕМ'));
    final gone = v.store.attachmentFile(at['plain']!.id);
    for (var i = 0; i < 60 && gone.existsSync(); i++) {
      await pumpIo(t, rounds: 2);
    }
    expect(gone.existsSync(), isFalse);
    expect(v.media.trash, isEmpty);
    // Another note needs it: its file is where it was.
    expect(v.store.attachmentFile(at['shared']!.id).existsSync(), isTrue);
    expect(v.get(a.id)?.title, 'Аист');
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('one by one: what is unticked stays', (t) async {
    await begin(t);
    unawaited(
      openFolderClean(t.element(find.byType(Scaffold).first), [home.id]),
    );
    await pumpIo(t, rounds: 20);
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await pumpIo(t, rounds: 12);
    }

    await tap(find.byKey(const Key('cleanLook')));
    expect(find.textContaining('Уйдёт 3'), findsOneWidget);
    debugPrint('S0');
    await tap(find.byKey(Key('gridTile_${at['plain']!.id}')));
    expect(find.textContaining('Уйдёт 2'), findsOneWidget);
    // Large, and the box is there too.
    await tap(find.byKey(Key('gridLook_${at['shared']!.id}')));
    expect(find.text('2 из 3'), findsOneWidget);
    await tap(find.byKey(const Key('lookTick')));
    debugPrint('S1');
    Navigator.pop(t.element(find.byKey(const Key('lookTick'))));
    await pumpIo(t, rounds: 20);
    expect(find.textContaining('Уйдёт 1'), findsOneWidget);
    expect(find.textContaining('Останется 2'), findsOneWidget);
    await tap(find.byKey(const Key('cleanDone')));
    await pumpIo(t, rounds: 12);
    expect(find.textContaining('оставлено 2'), findsOneWidget);
    expect(find.textContaining('1 из 3'), findsOneWidget);
    debugPrint('S2');
    await tap(find.byKey(const Key('cleanGo')));
    await tap(find.text('В КОРЗИНУ'));
    for (var i = 0; i < 60 && v.media.trash.isEmpty; i++) {
      await pumpIo(t, rounds: 2);
    }
    await pumpIo(t, rounds: 10);
    expect(
      {for (final x in v.get(a.id)!.attachments) x.id},
      {
        for (final k in ['cover', 'loved', 'plain', 'shared', 'paper'])
          at[k]!.id,
      },
    );
    await t.pump(const Duration(seconds: 10));
  });
}
