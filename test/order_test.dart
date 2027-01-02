import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/manga/chapters_order.dart';
import 'package:notty/ui/one_window.dart';
import 'package:notty/ui/widgets/move_grid.dart';

import 'fakes.dart';
import 'helpers.dart';

List<String> _ids(Node n) => [for (final c in chaptersOf(n)) c.id];

void main() {
  test('nothing is lost and the chosen stay together', () {
    for (var seed = 0; seed < 300; seed++) {
      final r = Random(seed);
      final l = [for (var i = 0; i < 1 + r.nextInt(12); i++) i]..shuffle(r);
      final some = {
        for (final x in l)
          if (r.nextInt(3) == 0) x,
      };
      final inOrder = [
        for (final x in l)
          if (some.contains(x)) x,
      ];
      final onto = l[r.nextInt(l.length)];
      for (final to in [
        movedOnto(l, some, onto),
        movedToPlace(l, some, r.nextInt(20) - 3),
      ]) {
        expect([...to]..sort(), [...l]..sort(), reason: '$seed');
        expect([
          for (final x in to)
            if (some.contains(x)) x,
        ], inOrder);
      }
      if (some.isNotEmpty && !some.contains(onto)) {
        final at = movedOnto(l, some, onto).indexOf(inOrder.first);
        expect(
          movedOnto(l, some, onto).sublist(at, at + some.length),
          inOrder,
          reason: '$seed $l $some $onto',
        );
      }
    }
    expect(movedOnto([1, 2, 3, 4], {1}, 3), [2, 3, 1, 4]);
    expect(movedOnto([1, 2, 3, 4], {4}, 2), [1, 4, 2, 3]);
    expect(movedToPlace([1, 2, 3, 4], {4}, 1), [4, 1, 2, 3]);
  });

  test('chapters keep the order set by hand, new ones find a place', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Кит',
      template: 'title',
    );
    n.data['kind'] = 'Манга';
    Chapter ch(String id, String no) =>
        Chapter(id: id, att: 'a$id', number: no);
    setChapters(n, [ch('b', '2'), ch('a', '1'), ch('x', '')]);
    expect(_ids(n), ['a', 'b', 'x']);
    orderChapters(n, ['x', 'a', 'b']);
    expect(hasOwnOrder(n), isTrue);
    // Any other change leaves it as it is.
    markChapters(n, {'x'}, true);
    expect(_ids(n), ['x', 'a', 'b']);
    expect(nextChapter(n)?.id, 'a');
    setChapters(n, [...chaptersOf(n), ch('c', '3'), ch('h', '1.5')]);
    expect(_ids(n), ['x', 'a', 'h', 'b', 'c']);
    orderChapters(n, null);
    expect(_ids(n), ['a', 'h', 'b', 'c', 'x']);
    // Put by hand as the numbers go: nothing to keep.
    orderChapters(n, _ids(n));
    expect(hasOwnOrder(n), isFalse);
  });

  testWidgets('chapters are pulled, chosen and sent far', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (var i = 1; i <= 6; i++)
          Chapter(id: 'c$i', att: 'a$i', number: '$i'),
      ]);
      await v.save(n);
      return n;
    });
    Navigator.push(
      t.element(find.byType(Scaffold).first),
      MaterialPageRoute<void>(
        builder: (_) => ChaptersOrderScreen(nodeId: n.id),
      ),
    ).ignore();
    await t.pumpAndSettle();
    final g = await t.startGesture(
      t.getCenter(find.byKey(const Key('chapterDrag_0'))),
    );
    await t.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, 16));
      await t.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await pumpIo(t);
    await t.pumpAndSettle();
    final after = _ids(v.get(n.id)!);
    expect(after.first, 'c2');
    expect(after.indexOf('c1'), inInclusiveRange(1, 3));

    await t.tap(find.text('Глава 5'));
    await t.tap(find.text('Глава 6'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('orderPlace')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('placeFirst')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(_ids(v.get(n.id)!).take(2), ['c5', 'c6']);
    await t.tap(find.byKey(const Key('orderByNumbers')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(_ids(v.get(n.id)!), ['c1', 'c2', 'c3', 'c4', 'c5', 'c6']);
  });

  testWidgets('held at the edge, the list goes on', (t) async {
    var l = [for (var i = 0; i < 90; i++) i];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, set) => OrderGrid<int>(
              items: l,
              onOrder: (x) => set(() => l = x),
              face: (x, _) => Text('п$x'),
            ),
          ),
        ),
      ),
    );
    final g = await t.startGesture(
      t.getCenter(find.byKey(const Key('order_0'))),
    );
    await t.pump(const Duration(milliseconds: 400));
    await g.moveTo(const Offset(300, 560));
    for (var i = 0; i < 400; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.moveTo(const Offset(300, 420));
    await t.pump(const Duration(milliseconds: 50));
    await g.up();
    await t.pumpAndSettle();
    expect(l.indexOf(0), greaterThan(60));
    expect(l.toSet().length, 90);
  });

  testWidgets('hasty taps open one window, a real second one stays', (t) async {
    final one = OneWindow();
    Future<void> open(BuildContext c, String name) async {
      // As a busy phone: the answer comes later than the next tap.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (c.mounted) {
        await Navigator.push<void>(
          c,
          MaterialPageRoute(
            builder: (_) => Scaffold(
              body: Center(
                child: Column(
                  children: [
                    Text('окно $name'),
                    Builder(
                      builder: (c) => TextButton(
                        onPressed: () => open(c, 'внутри'),
                        child: const Text('глубже'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
    }

    await t.pumpWidget(
      MaterialApp(
        navigatorObservers: [one],
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => open(c, 'первое'),
              child: const Text('открыть'),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await t.tap(find.text('открыть'));
      await t.pump(const Duration(milliseconds: 60));
    }
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    await t.tap(find.text('глубже'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.text('окно внутри'), findsOneWidget);
    nav.pop();
    await t.pumpAndSettle();
    expect(find.text('окно первое'), findsOneWidget);
    nav.pop();
    await t.pumpAndSettle();
    expect(find.text('открыть'), findsOneWidget);
    expect(nav.canPop(), isFalse);
  });

  testWidgets('the same sheet asked for twice, however late it comes', (
    t,
  ) async {
    final one = OneWindow();
    Future<void> ask(BuildContext c) async {
      // Seconds of counting before the answer.
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!c.mounted) return;
      await showModalBottomSheet<void>(
        context: c,
        isScrollControlled: true,
        builder: (_) => const SizedBox(height: 200, child: Text('лист')),
      );
    }

    await t.pumpWidget(
      MaterialApp(
        navigatorObservers: [one],
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => ask(c),
              child: const Text('открыть'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('открыть'));
    await t.pump(const Duration(milliseconds: 2800));
    await t.tap(find.text('открыть'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('лист'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(find.text('лист'), findsOneWidget);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pumpAndSettle();
    expect(find.text('лист'), findsNothing);
  });

  test('a tap meant for the former window does not reach the new one', () {
    final late = LateTaps.instance;
    ui.PointerData p(ui.PointerChange c, int device, int ms) => ui.PointerData(
      change: c,
      device: device,
      timeStamp: Duration(milliseconds: ms),
    );
    late.seenAt(const Duration(milliseconds: 5000));
    final got = late.pass([
      p(ui.PointerChange.add, 1, 4000),
      p(ui.PointerChange.down, 1, 4000),
      p(ui.PointerChange.move, 1, 4010),
      p(ui.PointerChange.up, 1, 5020),
      p(ui.PointerChange.down, 1, 5100),
      p(ui.PointerChange.up, 1, 5150),
    ]);
    expect(
      [for (final e in got) e.timeStamp.inMilliseconds],
      [4000, 5100, 5150],
    );
    // By another clock nothing is held back.
    late.seenAt(const Duration(hours: 5));
    expect(late.pass([p(ui.PointerChange.down, 2, 10)]), hasLength(1));
  });
}
