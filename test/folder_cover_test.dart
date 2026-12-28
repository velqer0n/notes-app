import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/covers.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/icon_picker.dart';

import 'fakes.dart';

void main() {
  testWidgets('a folder wears one or two photos chosen out of it', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (f, sub, ids) = (await t.runAsync(() async {
      final f = await v.createFolder(null, 'Папка');
      final sub = await v.createFolder(f.id, 'Внутри');
      final ids = <String>[];
      for (final (i, at) in [f, f, sub].indexed) {
        final n = await v.createNode(NodeType.note, at.id, title: 'Н$i');
        for (final j in [0, 1]) {
          ids.add(
            (await v.addFileAttachment(
              n,
              await writeImage('${s.root.path}/$i$j.png', 0x225588 + i * 90),
              kind: AttachmentKind.image,
            )).id,
          );
        }
      }
      return (f, sub, ids);
    }))!;
    expect(folderCovers(v, f), hasLength(2));
    expect(picturesInside(v, f), hasLength(6));
    unawaited(
      pickNoteIcon(
        t.element(find.byType(Scaffold).last),
        f,
      ).then((ok) => ok ? v.save(f) : null),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('folderCover_own')));
    // The pictures turn their wheels until they are read.
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await pumpIo(t, rounds: 20);
    await t.pumpAndSettle();
    final all = picturesInside(v, f);
    // The third takes the place of the first.
    for (final i in [0, 4, 3]) {
      await t.tap(find.byKey(Key('folderPhoto_$i')));
      await t.pump();
    }
    await t.tap(find.byKey(const Key('folderPhotosOk')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('iconOk')));
    await t.pumpAndSettle();
    await pumpIo(t);
    expect(folderPhotos(f), [all[4].id, all[3].id]);
    expect(folderCovers(v, f).map((c) => c.id), [all[4].id, all[3].id]);
    expect(ids, contains(all[4].id));
    // Behind a password now: it is not shown any more.
    // (Not in runAsync: the write before it was begun by the screen.)
    var locked = false;
    unawaited(v.setFolderPassword(sub.id, '1234').then((_) => locked = true));
    for (var i = 0; i < 20 && !locked; i++) {
      await pumpIo(t);
    }
    expect(locked, isTrue);
    expect(folderCovers(v, f).map((c) => c.id), [all[3].id]);
    f.data[coverKey] = 'none';
    expect(folderCovers(v, f), isEmpty);
    await t.pump(const Duration(seconds: 12));
  });
}
