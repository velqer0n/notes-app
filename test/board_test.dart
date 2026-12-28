import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/board.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/board_screen.dart';

import 'fakes.dart';

void main() {
  test('a board comes back as it was; broken pieces are left out', () {
    final n = Node(id: 'n', type: NodeType.note);
    var b = const Board().add([
      const BoardItem(
        id: 'a',
        kind: BoardKind.text,
        x: 1,
        y: 2,
        w: 100,
        text: 'Да',
      ),
      const BoardItem(
        id: 'b',
        kind: BoardKind.note,
        x: 300,
        y: 2,
        w: 220,
        ref: 'z',
      ),
    ]);
    b = b.connect('a', 'b');
    expect(b.links, hasLength(1));
    expect(identical(b.connect('b', 'a'), b), isTrue);
    expect(identical(b.connect('a', 'a'), b), isTrue);
    b.into(n);
    (n.data['board']['items'] as List).add({'k': 'who knows', 'id': 'q'});
    (n.data['board']['links'] as List).add({'id': 'l', 'a': 'a', 'b': 'gone'});
    final again = Board.of(n);
    expect(again.items.map((x) => x.id), ['a', 'b']);
    expect(again.links, hasLength(1));
    expect(n.searchText, contains('Да'));
    // Taken off: its arrows go with it.
    expect(again.remove('a').links, isEmpty);
  });

  testWidgets('laid out, moved, joined, taken off and back', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node n, f, hero, secret;
    await io(tester, () async {
      f = await v.createFolder(null, 'Тайна');
      hero = await v.createNode(NodeType.note, null, title: 'Героиня');
      secret = await v.createNode(NodeType.note, f.id, title: 'Разгадка');
      n = await v.createNode(NodeType.note, null, template: 'board');
      n.title = 'Теория';
      const Board([
            BoardItem(
              id: 'a',
              kind: BoardKind.text,
              x: 0,
              y: 0,
              w: 150,
              text: 'Кто?',
            ),
          ])
          .add([
            BoardItem(
              id: 'b',
              kind: BoardKind.note,
              x: 0,
              y: 200,
              w: 220,
              ref: hero.id,
            ),
            BoardItem(
              id: 'c',
              kind: BoardKind.note,
              x: 0,
              y: 400,
              w: 220,
              ref: secret.id,
            ),
          ])
          .into(n);
      await v.save(n);
    });
    // Only that there is a password matters here.
    f.data['lock'] = {'salt': '', 'hash': ''};
    v.relockFolders();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    BoardScreenState st() => tester.state(find.byType(BoardScreen));
    expect(find.text('Героиня'), findsOneWidget);
    // What is behind a password tells nothing here either.
    expect(find.text('Разгадка'), findsNothing);
    expect(find.text('Закрытая заметка'), findsOneWidget);

    Finder it(String id) => find.byKey(Key('board_$id'));
    final x0 = st().board.item('a')!.x;
    await tester.drag(it('a'), const Offset(120, 30));
    await pumpIo(tester);
    expect(st().board.item('a')!.x, greaterThan(x0 + 60));
    expect(st().selected, 'a');

    // Larger by its corner.
    final w0 = st().board.item('a')!.w;
    await tester.drag(
      find.byKey(const Key('boardHandle')),
      const Offset(80, 0),
    );
    await pumpIo(tester);
    expect(st().board.item('a')!.w, greaterThan(w0 + 30));

    // An arrow, then words on it.
    await tester.tap(find.byKey(const Key('boardArrow')));
    await tester.pump();
    await tester.tap(it('b'));
    await pumpIo(tester);
    expect(st().board.links.single.to, 'b');
    expect(st().selected, st().board.links.single.id);
    await tester.tap(find.byKey(const Key('boardHeads')));
    await pumpIo(tester);
    expect(st().board.links.single.heads, 2);

    // Two fingers: nearer; nothing moves.
    final was = st().board;
    final z = st().zoom;
    final mid = tester.getCenter(find.byKey(const Key('boardArea')));
    final f1 = await tester.startGesture(mid - const Offset(30, 0));
    final f2 = await tester.startGesture(mid + const Offset(30, 0));
    await f1.moveBy(const Offset(-60, 0));
    await f2.moveBy(const Offset(60, 0));
    await f1.up();
    await f2.up();
    await pumpIo(tester);
    expect(st().zoom, greaterThan(z));
    expect(st().board.toString() == was.toString(), isTrue);
    expect(st().board.item('b')!.y, was.item('b')!.y);
    await tester.tap(find.byKey(const Key('boardAll')));
    await tester.pump();

    // Off the board: the note stays, and it can be put back.
    if (st().selected != 'b') await tester.tap(it('b'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('boardOff')));
    await pumpIo(tester);
    expect(st().board.items, hasLength(2));
    expect(st().board.links, isEmpty);
    expect(v.get(hero.id), isNotNull);
    await tester.tap(find.byKey(const Key('boardUndo')));
    await pumpIo(tester);
    expect(st().board.items, hasLength(3));
    expect(st().board.links, hasLength(1));

    // Words added.
    await tester.tap(find.byKey(const Key('boardAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('boardAdd_text')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Новая мысль');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // Kept in the note.
    expect(Board.of(v.get(n.id)!).items.last.text, 'Новая мысль');
    await tester.pump(const Duration(seconds: 10));
  });
}
