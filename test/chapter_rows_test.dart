import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/chapter_rows.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

Node _node() => Node(id: 'n', type: NodeType.note)
  ..data['template'] = 'title'
  ..data['kind'] = 'Манга';

/// Chapters in volumes of these sizes.
void _fill(Node n, List<int> sizes) {
  var no = 0;
  setChapters(n, [
    for (final (v, size) in sizes.indexed)
      for (var i = 0; i < size; i++)
        Chapter(id: 'c${++no}', att: 'a$no', volume: '${v + 1}', number: '$no'),
  ]);
}

String _say(List<ChapterVolume> v, List<ChapterPiece> l) => [
  for (final p in l)
    if (p.fold case final f?)
      '[${f.whole ? f.volumes.map((i) => i + 1).join('+') : 'в ${p.volume + 1}'}'
          ' ${f.rows.first.from}-${f.rows.last.to}${f.read ? ' ✓' : ''}]'
    else if (p.row case final r?)
      '${r.from}-${r.to}',
].join(' ');

Future<Node> _open(WidgetTester t, void Function(Node) fill) async {
  episodeClock = () => DateTime(2026, 12, 20);
  addTearDown(() => episodeClock = DateTime.now);
  final (app, _) = await startApp(t);
  await setupVault(t);
  t.view.physicalSize = const Size(412, 1900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final v = app.vault;
  final n = await io(t, () async {
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Кит',
      template: 'title',
    );
    n.data['kind'] = 'Манга';
    fill(n);
    await v.save(n);
    return n;
  });
  unawaited(openNode(t.element(find.byType(Scaffold).first), n));
  await pumpIo(t);
  await t.pumpAndSettle();
  return v.get(n.id)!;
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await pumpIo(t);
  await t.pumpAndSettle();
}

void main() {
  test('read volumes are one fold, the others a line each', () {
    final n = _node();
    _fill(n, [9, 8, 9, 8, 8, 8, 5, 6, 5, 7, 6, 7]);
    markWatched(n, 1, 50, day: '2025-03');
    final v = chapterVolumes(n, 86);
    expect(v.length, 12);
    expect(v[6].label, 'Том 7');
    expect(
      _say(v, chapterPieces(n, v, openRows(n, v))),
      '[1+2+3+4+5+6 1-50 ✓] 51-55 56-61 62-66 67-73 74-79 80-86',
    );
  });

  test('a long volume goes by tens, most of them folded', () {
    final n = _node();
    _fill(n, [67, 67, 66]);
    markWatched(n, 1, 79, day: '');
    final v = chapterVolumes(n, 200);
    expect(v[1].rows.take(3), [
      (from: 68, to: 70),
      (from: 71, to: 80),
      (from: 81, to: 90),
    ]);
    expect(
      _say(v, chapterPieces(n, v, openRows(n, v))),
      '[1 1-67 ✓] [в 2 68-70 ✓] 71-80 81-90 91-100 101-110 [в 2 111-134] '
      '[3 135-200]',
    );
  });

  test('without volumes, and with names not to be trusted', () {
    final n = _node()..data['count'] = 86;
    markWatched(n, 1, 50, day: '');
    final v = chapterVolumes(n, 86);
    expect(
      _say(v, chapterPieces(n, v, openRows(n, v))),
      '[1 1-50 ✓] 51-60 61-70 71-80 81-86'.replaceFirst('[1 ', '[в 1 '),
    );
    final odd = _node();
    setChapters(odd, [
      for (final (i, vol) in ['1', '2', '1', '2'].indexed)
        Chapter(id: 'c$i', att: 'a$i', volume: vol, number: '${i + 1}'),
    ]);
    expect(chapterVolumes(odd, 4).single.label, '');
  });

  test('parts of a manga are its volumes', () {
    final n = _node();
    n.titleParts = [
      TitlePart(kind: 'Том', count: 5),
      TitlePart(kind: 'Том', count: 6),
    ];
    final v = chapterVolumes(n, 11);
    expect([for (final x in v) x.label], ['Том 1', 'Том 2']);
    expect(v[1].shown(6), 6);
  });

  testWidgets('a fold opens, a name marks its volume with a day', (t) async {
    final n = await _open(t, (n) {
      _fill(n, [9, 8, 9, 8, 8, 8, 5, 6, 5, 7, 6, 7]);
      for (final c in chaptersOf(n).take(50)) {
        markChapters(n, {c.id}, true, day: '2025-03');
      }
    });
    expect(find.text('Тома 1–6 · 1–50'), findsOneWidget);
    expect(find.byKey(const Key('ep_1')), findsNothing);
    expect(find.byKey(const Key('ep_51')), findsOneWidget);
    await _tap(t, 'chapterFold_1');
    await _tap(t, 'chapterLine_10');
    expect(find.byKey(const Key('ep_10')), findsOneWidget);
    await _tap(t, 'chapterFold_1');
    expect(find.byKey(const Key('ep_10')), findsNothing);

    await _tap(t, 'chapterName_51');
    await _tap(t, 'name_all');
    await _tap(t, 'watchYesterday');
    expect(watchedIn(n, 1, 55), 55);
    expect(chaptersOf(n).where((c) => c.read).length, 55);
    expect(watchDayOf(n, 51, 55), '2026-12-19');
    // Read to its end under the finger it does not fold.
    expect(find.byKey(const Key('ep_51')), findsOneWidget);
    await _tap(t, 'chapterName_51');
    await _tap(t, 'name_off');
    expect(watchedIn(n, 51, 55), 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('a slide goes over several lines', (t) async {
    final n = await _open(t, (n) => _fill(n, [5, 6, 5, 7]));
    final g = await t.startGesture(t.getCenter(find.byKey(const Key('ep_4'))));
    await t.pump(const Duration(milliseconds: 700));
    await g.moveTo(t.getCenter(find.byKey(const Key('ep_13'))));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(find.textContaining('4–13'), findsWidgets);
    await _tap(t, 'watchToday');
    expect(watchedIn(n, 4, 13), 10);
    expect(watchedTotal(n), 10);
  });

  testWidgets('the ribbon leads to a folded chapter', (t) async {
    await _open(t, (n) {
      _fill(n, [67, 67, 66]);
      markWatched(n, 1, 79, day: '');
    });
    expect(find.textContaining('вы здесь — 80'), findsOneWidget);
    expect(find.byKey(const Key('ep_150')), findsNothing);
    await t.ensureVisible(find.byKey(const Key('chapterRibbon')));
    final r = t.getRect(find.byKey(const Key('chapterRibbon')));
    await t.tapAt(Offset(r.left + r.width * 149.5 / 200, r.top + 16));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ep_150')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
