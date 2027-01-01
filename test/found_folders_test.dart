import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/filter/found_folders.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/data/templates.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:async';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('folders by what was found in them; a closed one is not told', () async {
    final (_, v) = await newVault();
    final pond = await v.createFolder(null, 'Пруд');
    final sea = await v.createFolder(null, 'Море');
    final shut = await v.createFolder(null, 'Закрыто');
    Future<Node> note(Node f, int score) async {
      final n = await v.createNode(NodeType.note, f.id, title: 'З$score');
      if (score > 0) n.data['rating'] = score;
      await v.save(n);
      return n;
    }

    final found = [
      await note(sea, 9),
      await note(pond, 5),
      await note(pond, 8),
      await note(pond, 0),
      await note(shut, 10),
    ];
    await v.setFolderPassword(shut.id, '1234');
    v.relockFolders();
    final l = foldersOf(v, found);
    expect(
      [for (final f in l) FoundFolders.said(f)],
      ['Пруд · 3 · ★ 6,5', 'Море · 1 · ★ 9'],
    );
    expect(foldersOf(v, found, but: pond.id).single.folder, sea);
  });

  testWidgets('a book left without a word is still a book', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final book = allCreateOptions().firstWhere((o) => o.key == 'Книга');
    unawaited(
      createAndOpen(
        t.element(find.byType(Scaffold).first),
        book.type,
        null,
        template: book.template,
        preset: book.preset,
      ),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    await relock(t, app);
    final n = app.vault.everyNote.singleWhere((n) => n.template != null);
    expect(n.str('kind'), 'Книга');
  });
}
