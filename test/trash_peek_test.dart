import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('a trashed folder keeps its contents reachable for a peek', () async {
    final (_, v) = await newVault();
    final folder = await v.createFolder(null, 'Папка');
    final sub = await v.createFolder(folder.id, 'Подпапка');
    final note = await v.createNode(NodeType.note, folder.id, title: 'Заметка');
    await v.createNode(NodeType.note, sub.id, title: 'Внутри подпапки');

    // Trash only the top folder.
    await v.trash(folder.id);

    // The folder is in the trash, its children are not listed at the root.
    expect(v.trashed().map((n) => n.id), contains(folder.id));
    expect(v.children(null).map((n) => n.id), isNot(contains(folder.id)));

    // But a peek can still reach what is inside, one level and deeper.
    final inside = v.children(folder.id).map((n) => n.id).toSet();
    expect(inside, containsAll([sub.id, note.id]));
    expect(v.children(sub.id), hasLength(1));
  });
}
