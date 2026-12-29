import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/shared_delete.dart';
import 'package:notty/ui/widgets/media_notes.dart';
import 'package:notty/ui/widgets/note_media.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  testWidgets('files shown elsewhere are asked about once', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node box, main_, fight, moments, secret;
    final all = <Attachment>[];
    await io(t, () async {
      box = await v.createFolder(null, 'Кит');
      main_ = await v.createNode(NodeType.note, box.id, title: 'Серии');
      fight = await v.createNode(NodeType.note, null, title: 'Бой');
      moments = await v.createNode(NodeType.note, null, title: 'Моменты');
      final shut = await v.createFolder(null, 'Тайная');
      secret = await v.createNode(NodeType.note, shut.id, title: 'Тайна');
      final d = await tempDir();
      for (var i = 0; i < 5; i++) {
        final f = File('${d.path}/$i.mp4')
          ..writeAsBytesSync(List.filled(1000 * (i + 1), i));
        all.add(
          await v.addFileAttachment(
            main_,
            f,
            kind: AttachmentKind.video,
            name: 'Серия $i.mp4',
          ),
        );
      }
      for (final a in all.take(3)) {
        await v.shareAttachmentTo(fight, a);
      }
      await v.shareAttachmentTo(moments, all[0]);
      await v.shareAttachmentTo(secret, all[4]);
      unawaited(v.setFolderPassword(shut.id, 'xyzt'));
    });
    for (var i = 0; i < 40 && !v.isBehindLock(secret); i++) {
      await pumpIo(t);
      v.relockFolders();
    }
    expect(v.isBehindLock(secret), isTrue);
    BuildContext ctx() => t.element(find.byType(Scaffold).last);
    Finder key(String k) => find.byKey(Key(k));
    Future<void> ask(Future<Object?> Function() what) async {
      unawaited(what());
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }

    Future<void> tap(String k) async {
      await t.ensureVisible(key(k));
      await t.pump();
      await t.tap(key(k));
      await pumpIo(t);
      await t.pump(const Duration(milliseconds: 500));
    }

    // One question for five; what is behind a password is not told of.
    await ask(() => deleteAttachments(ctx(), main_, all));
    expect(key('trashShared'), findsOne);
    expect(find.text('3 видео из 5 используются ещё в 2 заметках:'), findsOne);
    expect(find.text('• Бой · 3'), findsOne);
    expect(find.text('• Моменты · 1'), findsOne);
    expect(find.textContaining('• Тайна'), findsNothing);
    expect(find.textContaining('где сейчас не показано: 1'), findsOne);
    // The one behind the password frees nothing.
    final s0 = SharedFiles.of(v, [for (final a in all) (main_, a)]);
    expect((s0.bytesHere, s0.bytesAll), (4000, 10000));
    await t.tap(find.text('ОТМЕНА'));
    await t.pumpAndSettle();
    expect(main_.attachments, hasLength(5));

    // Only those shown nowhere else.
    await ask(() => deleteAttachments(ctx(), main_, all));
    await tap('trashSingle');
    expect(main_.attachments.map((a) => a.id), [
      for (final a in all.take(3)) a.id,
    ]);
    expect(key('trashShared'), findsNothing);
    await t.tap(find.text('ОТМЕНИТЬ').last);
    await pumpIo(t);
    expect(main_.attachments, hasLength(5));
    await t.pump(const Duration(seconds: 12));

    // Everywhere, and all of it back.
    final had = fight.attachments.map((a) => a.id).toSet();
    await ask(() => trashFromGallery(ctx(), [for (final a in all) (main_, a)]));
    await tap('trashAll');
    expect([main_, fight, moments].expand((n) => n.attachments), isEmpty);
    expect(secret.attachments, hasLength(1));
    expect(v.media.trash, hasLength(9));
    await t.tap(find.text('ОТМЕНИТЬ').last);
    await pumpIo(t);
    expect(main_.attachments, hasLength(5));
    expect(fight.attachments.map((a) => a.id).toSet(), had);
    expect(v.media.trash, isEmpty);
    await t.pump(const Duration(seconds: 12));

    // The whole folder, with one question as well.
    await ask(() => deleteItems(ctx(), [box.id]));
    expect(key('trashShared'), findsOne);
    expect(find.text('Удалить папку «Кит»?'), findsOne);
    expect(key('trashSingle'), findsNothing);
    await tap('trashAll');
    expect(v.get(box.id)!.isTrashed, isTrue);
    expect(key('lovedAsk'), findsNothing);
    expect(fight.attachments, isEmpty);
    await t.tap(find.text('ОТМЕНА').last);
    await pumpIo(t);
    expect(v.get(box.id)!.isTrashed, isFalse);
    expect(fight.attachments, hasLength(3));
    await t.pump(const Duration(seconds: 12));

    // Shown nowhere else: no such question.
    await ask(() => deleteAttachments(ctx(), main_, [all[3]]));
    expect(key('trashShared'), findsNothing);
    await pumpIo(t);
    expect(main_.attachments, hasLength(4));
    final s = SharedFiles.of(v, [(main_, all[1])]);
    expect(s.says, 'Видео используется ещё в 1 заметке:');
    expect((s.bytesHere, s.bytesAll), (0, 2000));
    await t.pump(const Duration(seconds: 12));
  });
}
