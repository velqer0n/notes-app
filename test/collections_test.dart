import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/author_of.dart';
import 'package:notty/data/comic_info.dart';
import 'package:notty/data/comic_name.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/screens/folder_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

Map<String, dynamic> _json(
  String title, {
  List<String> artists = const [],
  List<String> groups = const [],
  List<String> tags = const [],
}) => readComicInfo(
  'meta.json',
  utf8.encode(
    jsonEncode({
      'title': {'english': title},
      'num_pages': 90,
      'tags': [
        for (final a in artists) {'type': 'artist', 'name': a},
        for (final a in groups) {'type': 'group', 'name': a},
        for (final a in tags) {'type': 'tag', 'name': a},
      ],
    }),
  ),
)!.data;

void main() {
  test('a book of many is told from a comic of one', () {
    final many = _json('Summer Tales [English]', artists: ['A1', 'B2', 'C3']);
    expect(many['author'], manyAuthors);
    expect(many['artists'], ['A1', 'B2', 'C3']);
    expect(
      _json('Sea Anthology', artists: ['A1', 'B2'], groups: ['Club'])['author'],
      manyAuthors,
    );
    expect(
      _json('Sea', artists: ['A1', 'B2'], tags: ['anthology'])['author'],
      manyAuthors,
    );
    expect(
      comicName('[Various] Sea Tales [English]').data['author'],
      manyAuthors,
    );
    expect(
      comicName('[Various] Sea Tales').data.containsKey('artists'),
      isFalse,
    );
    // Two together, a circle of three, one's own collection.
    expect(_json('Sea', artists: ['A1', 'B2'])['author'], 'A1');
    expect(
      _json('Sea', artists: ['A1', 'B2', 'C3'], groups: ['Club'])['author'],
      'Club',
    );
    expect(comicName('[Club (A1, B2, C3)] Sea').data['author'], 'Club');
    expect(comicName('[A1] Sea Anthology').data['author'], 'A1');
  });

  test(
    'it goes to nobody\'s folder; the folders of its people know it',
    () async {
      final (_, v) = await newVault();
      final own = await v.createNode(NodeType.folder, null, title: 'Kano');
      final other = await v.createNode(NodeType.folder, null, title: 'Blue');
      Future<Node> book(String title, String? at, List<String> by) async {
        final n = await v.createNode(NodeType.note, at, title: title);
        n.data.addAll({
          'template': 'title',
          'author': manyAuthors,
          'artists': by,
        });
        await v.save(n);
        return n;
      }

      final b = await book('Tales', null, ['Tori', 'kano']);
      await book('Inside', own.id, ['Kano', 'Tori']);
      await book('Others', null, ['Tori', 'Rin']);
      expect(collectionsOf(v, own), [b]);
      expect(collectionsOf(v, other), isEmpty);
      expect(authorFolders(v, manyAuthors), isEmpty);
      await v.createNode(NodeType.folder, null, title: manyAuthors);
      final found = FoundFolder(
        'x',
        [
          for (final t in ['One', 'Two'])
            FoundGroup('', FoundKind.chapters, t, [
                FoundItem(
                  const [],
                  chapter: (title: t, volume: '', number: '1', name: ''),
                ),
              ])
              ..about = {
                'author': manyAuthors,
                'artists': ['Kano', 'Tori'],
              },
        ],
        0,
        0,
      );
      expect(authorShelves(v, found, null), isEmpty);
    },
  );

  testWidgets('the line in the folder opens the book itself', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node own, b;
    await io(t, () async {
      own = await v.createNode(NodeType.folder, null, title: 'Kano');
      b = await v.createNode(NodeType.note, null, title: 'Tales');
      b.data.addAll({
        'author': manyAuthors,
        'artists': ['Kano', 'Tori'],
      });
      await v.save(b);
    });
    Navigator.of(t.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(builder: (_) => FolderScreen(folderId: own.id)),
    );
    await pumpUntil(t, find.byKey(Key('inCollection_${b.id}')));
    await t.pumpAndSettle();
    expect(find.text('В сборниках: 1'), findsOneWidget);
    await t.tap(find.byKey(Key('inCollection_${b.id}')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Tales'), findsWidgets);
    expect(find.byKey(const Key('inCollections')), findsNothing);
    expect(v.everyNote, hasLength(1));
  });
}
