import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/library_refresh.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('the library is brought up to date; what is yours stays', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    // Avatar of the King as the list import left it: every part an ONA,
    // so an extra; the fourth season announced; one part marked by hand.
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Аватар короля',
      template: 'title',
    );
    t.data['shiki'] = 'a33926';
    final own = File('${tmp.path}/mine.jpg')..writeAsBytesSync([1, 2, 3]);
    final mine = await v.addFileAttachment(
      t,
      own,
      kind: AttachmentKind.image,
      name: 'моё.jpg',
    );
    t.titleParts = [
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a33926', poster: mine.id),
      TitlePart(kind: 'Фильм', count: 1, src: 'a40080', rating: 8),
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a37932', note: 'моё'),
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a60513'),
      TitlePart(kind: 'OVA / спешл', src: 'a62244', soon: true),
      TitlePart(kind: 'OVA / спешл', count: 17, src: 'a49559', extraSet: true),
    ];
    t.gallery = [mine.id];
    await v.save(t);
    s.web[shikiFranchiseUrl(const ShikiRef(33926))] = jsonFixture(33926);
    s.graphql = (body) => {
      'data': {
        'animes': [
          {
            'id': '37932',
            'kind': 'ona',
            'status': 'released',
            'episodes': 12,
            'description': 'Близится [b]чемпионат[/b].',
            'airedOn': {'year': 2020, 'month': 9, 'day': 25},
            'poster': {'originalUrl': '/uploads/poster/animes/37932/a.jpg'},
          },
          {
            'id': '62244',
            'status': 'anons',
            'description': 'Четвёртый сезон.',
            'airedOn': {'year': 2027, 'month': 3},
          },
          {
            'id': '33926',
            'kind': 'ona',
            'status': 'released',
            'episodes': 12,
            'poster': {'originalUrl': '/uploads/poster/animes/33926/b.jpg'},
          },
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    final n = v.get(t.id)!;
    final p = n.titleParts;
    // Seasons by the sequel chain; the mini-theatre stays an extra, the
    // part marked by hand keeps its tick, the announcement waits.
    expect(p.map((x) => x.extra), [false, false, false, true, true, true]);
    // Web seasons of the main story are seasons, not «OVA / спешл».
    expect(p[0].kind, 'Сезон');
    expect(p[2].kind, 'Сезон');
    expect(p[5].kind, 'OVA / спешл');
    expect(p[2].about, 'Близится чемпионат.');
    expect(p[2].note, 'моё');
    expect(p[1].rating, 8);
    expect(p[4].soon, isTrue);
    expect(p[4].expected, 'в марте 2027');
    // Your own picture stays the part's poster; a missing one is fetched.
    expect(p[0].poster, mine.id);
    expect(p[2].poster, isNotEmpty);
    // The title's poster was too small (3 bytes, no size): kept as is.
    expect(n.gallery.first, mine.id);
    expect(r.titles, 1);
    expect(r.about, greaterThanOrEqualTo(1));
    expect(r.extras, 2);
    expect(r.summary, contains('сезонов и допов разложено: 2'));

    // Again: nothing more to do.
    final again = await refreshLibrary(v, s);
    expect(again.extras, 0);
    expect(again.about, 0);
  });

  test('a single film gets its card with the title\'s poster', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Тоннель в лето',
      template: 'title',
    );
    t.data['shiki'] = 'a51020';
    t.data['year'] = '2022';
    await v.save(t);
    s.graphql = (_) => {
      'data': {
        'animes': [
          {
            'id': '51020',
            'status': 'released',
            'kind': 'movie',
            'episodes': 1,
            'description': 'Тоннель исполняет желания.',
            'poster': {'originalUrl': '/uploads/poster/animes/51020/a.jpg'},
          },
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    final n = v.get(t.id)!;
    final p = n.titleParts.single;
    expect(p.kind, 'Фильм');
    expect(p.count, 1);
    expect(p.year, '2022');
    expect(p.about, 'Тоннель исполняет желания.');
    // One picture for both: the title's poster.
    expect(n.gallery, hasLength(1));
    expect(p.poster, n.gallery.first);
    expect(s.downloads, hasLength(1));
    expect(r.cards, 1);
  });

  test('a franchise kept as one list is left as it is', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    final t = await v.createNode(NodeType.note, null, template: 'title');
    t.data['shiki'] = 'a1';
    t.data['count'] = 48;
    await v.save(t);
    s.graphql = (_) => {
      'data': {
        'animes': [
          {'id': '1', 'status': 'released', 'kind': 'tv', 'episodes': 24},
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    expect(v.get(t.id)!.hasParts, isFalse);
    expect(r.cards, 0);
  });

  test('offline: says so, changes nothing', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    final t = await v.createNode(NodeType.note, null, template: 'title');
    t.data['shiki'] = 'a1';
    await v.save(t);
    s.graphql = (_) => throw const SocketException('нет сети');
    final r = await refreshLibrary(v, s);
    expect(r.offline, isTrue);
    expect(r.summary, contains('проверьте интернет'));
  });

  testWidgets('a folder is refreshed alone, from its menu', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final asked = <String>[];
    services.graphql = (body) {
      asked.add(jsonEncode(body));
      return {
        'data': {'animes': []},
      };
    };
    await tester.runAsync(() async {
      final f = await v.createNode(NodeType.folder, null, title: 'Сёнен');
      for (final (title, id, folder) in [
        ('Наруто', 'a20', f.id),
        ('Тетрадь смерти', 'a1535', null),
      ]) {
        final t = await v.createNode(
          NodeType.note,
          folder,
          title: title,
          template: 'title',
        );
        t.data['shiki'] = id;
        await v.save(t);
      }
      await v.createNode(NodeType.folder, null, title: 'Пусто');
    });
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // A folder without anime from Shikimori does not offer it.
    await tester.longPress(find.text('Пусто'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('action_shikiRefresh')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сёнен'));
    await tester.pumpAndSettle();
    final item = find.byKey(const Key('action_shikiRefresh'));
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pump();
    // In the background: the bar shows it, its «ИТОГ» opens the report.
    expect(find.byKey(const Key('workBar')), findsOneWidget);
    await waitWork(tester);
    await tester.tap(find.byKey(const Key('workAction')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('libraryReport')), findsOneWidget);
    // Only the folder's anime went out.
    expect(asked.join(), contains('20'));
    expect(asked.join(), isNot(contains('1535')));
  });
}

Object? jsonFixture(int id) => jsonDecode(
  File('test/fixtures/shiki_franchise_$id.json').readAsStringSync(),
);
