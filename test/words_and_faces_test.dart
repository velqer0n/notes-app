import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/backup_check.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/ocr.dart';
import 'package:notty/ui/widgets/note_media.dart' show attachmentAction;

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('words go where the kind shows them, the hidden ones come back', () {
    Node of(NodeType t) => Node(id: 'n', type: t);
    final a = of(NodeType.account)..data['notes'] = 'старое';
    addWords(a, 'новое');
    expect((a.str('notes'), a.text), ('старое\n\nновое', ''));
    final p = of(NodeType.person);
    addWords(p, 'новое');
    expect(p.str('about'), 'новое');
    final c = of(NodeType.checklist);
    addWords(c, 'хлеб\n\n молоко ');
    expect(c.items.map((i) => i.text), ['хлеб', 'молоко']);
    // Put into an account before, where nobody saw them.
    final lost = of(NodeType.account)
      ..data['notes'] = 'видно'
      ..text = 'не видно';
    expect(migrateLegacy(lost), isTrue);
    expect((lost.str('notes'), lost.text), ('видно\n\nне видно', ''));
    expect(migrateLegacy(lost), isFalse);
  });

  test('the gallery of the phone first, whatever an old try has left', () {
    expect(AppSettings.fromJson({'ownPicker': true}).ownPicker, isFalse);
    final chosen = const AppSettings().copyWith(ownPicker: true);
    expect(AppSettings.fromJson(chosen.toJson()).ownPicker, isTrue);
  });

  testWidgets('a note in an account is one record, named as an account', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    BuildContext on() => t.element(find.byType(Scaffold).last);
    unawaited(createAndOpen(on(), NodeType.account, null));
    await pumpIo(t);
    await t.pumpAndSettle();
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Заметка',
    );
    await t.ensureVisible(field);
    await t.enterText(field, 'сказано в учётке');
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t);
    final n = app.vault.all.single;
    // Words of a photo are seen at once and do not wipe the typed ones.
    await t.runAsync(() => appendToNote(on(), n, 'с фото'));
    await t.pumpAndSettle();
    expect(find.text('сказано в учётке\n\nс фото'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await pumpIo(t);
    expect(app.vault.all, hasLength(1));
    expect(n.displayTitle, 'Учётка без названия');
    expect(find.text('Учётка без названия'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('the photo of a person: from those of the note, of others', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (p, first, second, far) = (await t.runAsync(() async {
      Future<Attachment> put(Node n, String name) async => v.addFileAttachment(
        n,
        await writeImage('${s.root.path}/$name', 0x225588),
        kind: AttachmentKind.image,
      );
      final p = await v.createNode(NodeType.person, null, title: 'Дядя');
      final o = await v.createNode(NodeType.note, null, title: 'Поездка');
      return (
        p,
        await put(p, 'a.png'),
        await put(p, 'b.png'),
        await put(o, 'c.png'),
      );
    }))!;
    expect(p.gallery, isEmpty, reason: 'only attached');
    final context = t.element(find.byType(Scaffold).last);
    unawaited(openNode(context, p));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('personAvatar')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mainPhoto_here')));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('posterOpt_${second.id}')));
    await t.pumpAndSettle();
    await pumpIo(t);
    expect(p.gallery, [second.id]);
    expect(p.data['photoId'], second.id);

    await t.tap(find.byKey(const Key('personPhotoChange')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mainPhoto_notty')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byKey(Key('pickMedia_${first.id}')), findsNothing);
    await t.tap(find.byKey(Key('pickMedia_${far.id}')));
    await t.pumpAndSettle();
    await pumpIo(t);
    expect(p.gallery, [far.id, second.id]);
    expect(p.attachments, hasLength(3));

    // From the menu of a photo: it goes first, the others stay.
    await t.runAsync(() => attachmentAction(context, p, first, 'cover'));
    expect(p.gallery, [first.id, far.id, second.id]);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('«+» at the strip: a photo of this very note', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (p, a, b) = (await t.runAsync(() async {
      final p = await v.createNode(NodeType.person, null, title: 'Дядя');
      Future<Attachment> put(String name) async => v.addFileAttachment(
        p,
        await writeImage('${s.root.path}/$name', 0x225588),
        kind: AttachmentKind.image,
      );
      final a = await put('a.png'), b = await put('b.png');
      p.gallery = [b.id];
      await v.save(p);
      return (p, a, b);
    }))!;
    unawaited(openNode(t.element(find.byType(Scaffold).last), p));
    await pumpIo(t);
    await t.pumpAndSettle();
    final add = find.byKey(const Key('galleryMore'));
    await t.ensureVisible(add);
    await t.tap(add);
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('addHere')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byKey(Key('posterOpt_${b.id}')), findsNothing);
    await t.tap(find.byKey(Key('posterOpt_${a.id}')));
    await t.pumpAndSettle();
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(p.gallery, [b.id, a.id]);
    expect(p.attachments, hasLength(2), reason: 'no second copy');
    // Nothing left to offer.
    await t.ensureVisible(add);
    await t.tap(add);
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('addNotty')), findsOneWidget);
    expect(find.byKey(const Key('addHere')), findsNothing);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('files of the notes looked through: whole, spoiled, gone', (
    t,
  ) async {
    await t.runAsync(() async {
      final (store, v) = await newVault();
      final dir = await tempDir();
      final n = await v.createNode(NodeType.note, null, title: 'Моя');
      final ids = <String>[];
      for (final x in ['цел.txt', 'битый.txt', 'пропал.txt']) {
        final f = File('${dir.path}/$x')
          ..writeAsBytesSync(List.filled(3000, 7));
        ids.add(
          (await v.addFileAttachment(n, f, kind: AttachmentKind.file)).id,
        );
      }
      var r = await checkFiles(v);
      expect((r.ok, r.files, r.notes), (true, 3, 1));
      final bad = store.attachmentFile(ids[1]);
      final b = bad.readAsBytesSync();
      b[b.length ~/ 2] ^= 1;
      bad.writeAsBytesSync(b);
      store.attachmentFile(ids[2]).deleteSync();
      r = await checkFiles(v);
      expect(r.files, 1);
      expect(r.badFiles, ['битый.txt — «Моя»']);
      expect(r.lost, ['пропал.txt — «Моя»']);
    });
  });
}
