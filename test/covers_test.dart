import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/covers.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/item_icon.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t);
  await t.pumpAndSettle();
}

/// [big]: heavy enough to be made small first.
Future<Attachment> _photo(
  Vault v,
  Node n,
  String name, {
  bool big = false,
}) async {
  final d = await tempDir();
  final f = await writeImage(
    '${d.path}/p.bmp',
    0x446688 + name.hashCode % 99,
    width: big ? 500 : 30,
    height: big ? 900 : 40,
  );
  return v.addFileAttachment(n, f, kind: AttachmentKind.image, name: name);
}

void main() {
  testWidgets('a note shows its first photo, the last, one chosen or none', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(
      t,
      () => v.createNode(NodeType.note, null, title: 'Кит'),
    );
    expect(coverOf(v, n), isNull);
    final ids = await io(t, () async {
      return [
        for (final (i, s) in ['а.bmp', 'б.bmp', 'в.bmp'].indexed)
          (await _photo(v, n, s, big: i == 0)).id,
      ];
    });
    expect(coverOf(v, n)!.id, ids.first);
    ItemIcon icon() => t.widget<ItemIcon>(
      find.descendant(
        of: find
            .ancestor(of: find.text('Кит'), matching: find.byType(InkWell))
            .first,
        matching: find.byType(ItemIcon),
      ),
    );
    await _settle(t);
    await _settle(t);
    // The big one is made small and kept so.
    expect(icon().photo, isNotNull);
    expect(icon().photo!.length, lessThan(200 << 10));
    expect(find.byKey(Key('photos_${n.id}')), findsOneWidget);

    unawaited(showItemActions(t.element(find.byType(Scaffold).last), n));
    await _settle(t);
    await tapInMenu(t, 'action_icon');
    await _settle(t);
    await t.tap(find.byKey(const Key('coverPhoto_1')));
    await _settle(t);
    await t.tap(find.byKey(const Key('iconOk')));
    await _settle(t);
    expect(coverOf(v, n)!.id, ids[1]);

    n.data.remove('photoId');
    n.data[coverKey] = 'last';
    expect(coverOf(v, n)!.id, ids.last);
    n.data[coverKey] = 'none';
    expect(coverOf(v, n), isNull);
    n.data.remove(coverKey);
    n.data['emblem'] = 'heart';
    expect(coverOf(v, n), isNull);
  });

  testWidgets('passwords and papers do not look out', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (f, sub, top, doc) = (await t.runAsync(() async {
      final f = await v.createFolder(null, 'Тайны');
      final top = await v.createFolder(null, 'Верх');
      final sub = await v.createFolder(top.id, 'Внутри');
      final a = await v.createNode(NodeType.note, f.id, title: 'А');
      final b = await v.createNode(NodeType.note, sub.id, title: 'Б');
      final doc = await v.createNode(
        NodeType.note,
        null,
        title: 'Паспорт',
        template: 'doc',
      );
      for (final n in [a, b, doc]) {
        await _photo(v, n, 'p.bmp');
      }
      return (f, sub, top, doc);
    }))!;
    expect(coverOf(v, doc), isNull);
    expect(folderCovers(v, f), hasLength(1));
    // A folder in a folder is looked into.
    expect(folderCovers(v, top), hasLength(1));
    await t.runAsync(() => v.setFolderPassword(f.id, '1234'));
    await t.runAsync(() => v.setFolderPassword(sub.id, '1234'));
    expect(folderCovers(v, f), isEmpty);
    expect(folderCovers(v, top), isEmpty);
    await _settle(t);
    expect(find.byKey(const Key('folderPictures')), findsNothing);
  });
}
