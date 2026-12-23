import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notty/app_state.dart';
import 'package:notty/core/card_utils.dart';
import 'package:notty/data/graph.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/stats.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/export_text.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<Node> note(Vault v, String title, {String? template, String? parent}) =>
    v.createNode(NodeType.note, parent, title: title, template: template);

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  group('relations', () {
    test('stored once, seen from both sides with the inverse kind', () async {
      final (_, v) = await newVault();
      final itachi = await note(v, 'Итачи', template: 'character');
      final fugaku = await note(v, 'Фугаку', template: 'character');
      await v.addRelation(itachi, 'parent', fugaku);

      final fromChild = v.relationsOf(itachi).single;
      expect(fromChild.kind.id, 'parent');
      expect(fromChild.header, 'Родители');
      expect(fromChild.other.id, fugaku.id);
      expect(fromChild.own, isTrue);

      final fromParent = v.relationsOf(fugaku).single;
      expect(fromParent.kind.id, 'child');
      expect(fromParent.header, 'Дети');
      expect(fromParent.other.id, itachi.id);
      expect(fromParent.own, isFalse);
      // Only one note was written to.
      expect(fugaku.relations, isEmpty);
    });

    test('no duplicates, in either direction; self-links refused', () async {
      final (_, v) = await newVault();
      final a = await note(v, 'A');
      final b = await note(v, 'B');
      expect(await v.addRelation(a, 'parent', b), isNotNull);
      expect(await v.addRelation(a, 'parent', b), isNull);
      // "B is A's parent" == "A is B's child".
      expect(await v.addRelation(b, 'child', a), isNull);
      expect(await v.addRelation(a, 'friend', b), isNotNull);
      expect(await v.addRelation(b, 'friend', a), isNull);
      await expectLater(
        () => v.addRelation(a, 'friend', a),
        throwsA(isA<VaultException>()),
      );
    });

    test('custom relation shows its own inverse label', () async {
      final (_, v) = await newVault();
      final a = await note(v, 'Наруто');
      final b = await note(v, 'Курама');
      await v.addRelation(
        a,
        'custom',
        b,
        label: 'хвостатый',
        inverseLabel: 'джинчурики',
      );
      expect(v.relationsOf(a).single.header, 'хвостатый');
      expect(v.relationsOf(b).single.header, 'джинчурики');
    });

    test('members of a group, added from either side', () async {
      final (_, v) = await newVault();
      final akatsuki = await note(v, 'Акацуки', template: 'group');
      final itachi = await note(v, 'Итачи', template: 'character');
      final pain = await note(v, 'Пейн', template: 'character');
      final kisame = await note(v, 'Кисамэ', template: 'character');
      await v.addRelation(itachi, 'member', akatsuki);
      await v.addRelation(akatsuki, 'hasMember', kisame);
      await v.addRelation(akatsuki, 'leader', pain);
      expect(v.membersOf(akatsuki).map((n) => n.title).toSet(), {
        'Итачи',
        'Кисамэ',
        'Пейн',
      });
      expect(v.relationsOf(pain).single.header, 'Возглавляет');
    });

    test('trashed notes drop out; removing and notes work', () async {
      final (_, v) = await newVault();
      final a = await note(v, 'A');
      final b = await note(v, 'B');
      final r = (await v.addRelation(a, 'enemy', b))!;
      await v.setRelationNote(a.id, r.id, ' заклятый ');
      expect(v.relationsOf(b).single.note, 'заклятый');
      await v.trash(b.id);
      expect(v.relationsOf(a), isEmpty);
      await v.restore(b.id);
      expect(v.relationsOf(a), hasLength(1));
      await v.removeRelation(a.id, r.id);
      expect(v.relationsOf(a), isEmpty);
      expect(a.data.containsKey('relations'), isFalse);
    });

    test('relations survive reopening the vault', () async {
      final (store, v) = await newVault();
      final a = await note(v, 'A');
      final b = await note(v, 'B');
      await v.addRelation(a, 'sibling', b, note: 'старший брат');
      await v.flush();
      final v2 = await reopen(store);
      final r = v2.relationsOf(v2.get(b.id)!).single;
      expect(r.kind.id, 'sibling');
      expect(r.note, 'старший брат');
    });
  });

  group('[[links]]', () {
    test('titles resolve ignoring case and ё, nearest folder first', () async {
      final (_, v) = await newVault();
      final f1 = await v.createFolder(null, 'Наруто');
      final f2 = await v.createFolder(null, 'Боруто');
      final a = await note(v, 'Сасукэ Учиха', parent: f1.id);
      final b = await note(v, 'Сасукэ Учиха', parent: f2.id);
      final from = await note(v, 'Итачи', parent: f2.id);
      expect(v.resolveTitle('сасукэ  учиха', near: from)!.id, b.id);
      expect(v.resolveTitle('Сасукэ Учиха')!.id, a.id); // oldest
      final yo = await note(v, 'Ёж');
      expect(v.resolveTitle('еж')!.id, yo.id);
      expect(v.resolveTitle('Никто'), isNull);
    });

    test('backlinks include links written in text and sections', () async {
      final (_, v) = await newVault();
      final sasuke = await note(v, 'Саске');
      final a = await note(v, 'Итачи');
      a.text = 'Брат: [[Саске]].';
      await v.save(a);
      final b = await note(v, 'Наруто');
      b.sections = [Section(title: 'Друзья', text: 'Лучший друг — [[саске]]')];
      await v.save(b);
      expect(v.backlinks(sasuke.id).map((n) => n.title).toSet(), {
        'Итачи',
        'Наруто',
      });
      b.sections = [];
      await v.save(b);
      expect(v.backlinks(sasuke.id).map((n) => n.title), ['Итачи']);
    });

    test('unfinished [[ before the cursor is detected', () {
      expect(openWikiQuery('Брат [[Са', 9), (start: 5, query: 'Са'));
      expect(openWikiQuery('Брат [[Са]] ', 12), isNull);
      expect(openWikiQuery('нет ссылки', 4), isNull);
      expect(openWikiQuery('[[', 2), (start: 0, query: ''));
    });
  });

  group('graph', () {
    Future<(Vault, Map<String, Node>)> uchiha() async {
      final (_, v) = await newVault();
      final m = <String, Node>{};
      for (final n in [
        'Фугаку',
        'Микото',
        'Итачи',
        'Саске',
        'Сарада',
        'Сакура',
        'Клан',
        'Акацуки',
      ]) {
        m[n] = await note(
          v,
          n,
          template: n == 'Клан' || n == 'Акацуки' ? 'group' : 'character',
        );
      }
      await v.addRelation(m['Итачи']!, 'parent', m['Фугаку']!);
      await v.addRelation(m['Итачи']!, 'parent', m['Микото']!);
      await v.addRelation(m['Фугаку']!, 'child', m['Саске']!);
      await v.addRelation(m['Саске']!, 'parent', m['Микото']!);
      await v.addRelation(m['Фугаку']!, 'spouse', m['Микото']!);
      await v.addRelation(m['Итачи']!, 'sibling', m['Саске']!);
      await v.addRelation(m['Сарада']!, 'parent', m['Саске']!);
      await v.addRelation(m['Сарада']!, 'parent', m['Сакура']!);
      await v.addRelation(m['Саске']!, 'spouse', m['Сакура']!);
      await v.addRelation(m['Итачи']!, 'member', m['Клан']!);
      await v.addRelation(m['Итачи']!, 'member', m['Акацуки']!);
      return (v, m);
    }

    test('depth limits the neighbourhood', () async {
      final (v, m) = await uchiha();
      final g1 = buildGraph(v, centerId: m['Акацуки']!.id, depth: 1);
      expect(g1.nodes.map((n) => n.title).toSet(), {'Акацуки', 'Итачи'});
      final g2 = buildGraph(v, centerId: m['Акацуки']!.id, depth: 2);
      expect(
        g2.nodes.map((n) => n.title),
        containsAll(['Фугаку', 'Саске', 'Клан']),
      );
      expect(g2.nodes.map((n) => n.title), isNot(contains('Сарада')));
      final all = buildGraph(v);
      expect(all.nodes, hasLength(8));
      expect(all.hasFamily, isTrue);
    });

    test('family tree puts generations in rows, spouses together', () async {
      final (v, m) = await uchiha();
      final g = buildGraph(v, centerId: m['Итачи']!.id, depth: 3);
      final t = familyLayout(g);
      int gen(String n) => t.generation[m[n]!.id]!;
      expect(gen('Итачи'), 0);
      expect(gen('Саске'), 0);
      expect(gen('Фугаку'), -1);
      expect(gen('Микото'), -1);
      expect(gen('Сакура'), 0);
      expect(gen('Сарада'), 1);
      // Organisations are not part of the family tree.
      expect(t.generation.containsKey(m['Акацуки']!.id), isFalse);
      Offset p(String n) => t.positions[m[n]!.id]!;
      expect(p('Фугаку').dy, lessThan(p('Итачи').dy));
      expect(p('Итачи').dy, lessThan(p('Сарада').dy));
      expect(p('Итачи').dy, p('Саске').dy);
      // Spouses side by side.
      expect((p('Фугаку').dx - p('Микото').dx).abs(), closeTo(120, 0.1));
      expect((p('Саске').dx - p('Сакура').dx).abs(), closeTo(120, 0.1));
      // Nobody overlaps.
      final all = t.positions.values.toList();
      for (var i = 0; i < all.length; i++) {
        for (var j = i + 1; j < all.length; j++) {
          expect((all[i] - all[j]).distance, greaterThan(50));
        }
      }
    });

    test('spring layout is deterministic and spreads nodes out', () async {
      final (v, m) = await uchiha();
      final g = buildGraph(v, centerId: m['Итачи']!.id, depth: 3);
      final a = forceLayout(g), b = forceLayout(g);
      expect(a, b);
      final pts = a.values.toList();
      for (var i = 0; i < pts.length; i++) {
        expect(pts[i].dx, greaterThanOrEqualTo(0));
        expect(pts[i].dy, greaterThanOrEqualTo(0));
        for (var j = i + 1; j < pts.length; j++) {
          expect((pts[i] - pts[j]).distance, greaterThan(40));
        }
      }
    });

    test('a big graph stays fast', () async {
      final (_, v) = await newVault();
      final nodes = [for (var i = 0; i < 200; i++) await note(v, 'N$i')];
      for (var i = 1; i < nodes.length; i++) {
        await v.addRelation(nodes[i], 'friend', nodes[i ~/ 3]);
      }
      final sw = Stopwatch()..start();
      final g = buildGraph(v);
      final pos = forceLayout(g);
      expect(pos, hasLength(200));
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });

  group('reminders', () {
    test('next time for every repeat kind', () {
      final now = DateTime(2026, 3, 10, 12);
      final once = Reminder(at: DateTime(2026, 3, 10, 11));
      expect(once.nextAfter(now), isNull);
      expect(
        Reminder(at: DateTime(2026, 3, 11, 9)).nextAfter(now),
        DateTime(2026, 3, 11, 9),
      );
      final daily = Reminder(
        at: DateTime(2026, 1, 1, 8, 30),
        repeat: Repeat.day,
      );
      expect(daily.nextAfter(now), DateTime(2026, 3, 11, 8, 30));
      final weekly = Reminder(
        at: DateTime(2026, 1, 5, 18),
        repeat: Repeat.week,
      ); // Monday
      expect(weekly.nextAfter(now), DateTime(2026, 3, 16, 18));
      final monthly = Reminder(
        at: DateTime(2026, 1, 31, 10),
        repeat: Repeat.month,
      );
      expect(monthly.nextAfter(now), DateTime(2026, 3, 31, 10));
      expect(
        monthly.nextAfter(DateTime(2026, 2, 1)),
        DateTime(2026, 2, 28, 10),
      );
      final yearly = Reminder(
        at: DateTime(2020, 2, 29, 9),
        repeat: Repeat.year,
      );
      expect(yearly.nextAfter(now), DateTime(2027, 2, 28, 9));
      expect(
        weekly.occurrences(DateTime(2026, 3, 1), DateTime(2026, 4, 1)).length,
        5,
      );
    });

    test('calendar events and the notification plan', () async {
      final now = DateTime(2026, 3, 10, 12);
      final dir = await tempDir();
      final services = FakeServices(dir);
      final app = AppState(
        services,
        iterations: testIterations,
        autoBackupAllowed: false,
        clock: () => now,
      );
      await app.init(root: dir);
      await app.setup('pw');
      final v = app.vault;
      v.clock = () => now;
      final n = await note(v, 'Новая серия');
      n.reminder = Reminder(
        at: DateTime(2026, 3, 12, 20),
        repeat: Repeat.week,
        text: 'смотреть',
      );
      await v.save(n);
      final mom = await v.createNode(NodeType.person, null, title: 'Мама');
      mom.data['birthday'] = '1970-03-15';
      await v.save(mom);
      final old = await note(v, 'Прошло');
      old.reminder = Reminder(at: DateTime(2026, 3, 1));
      await v.save(old);

      final ev = v.events(DateTime(2026, 3, 1), DateTime(2026, 4, 1));
      // 12, 19, 26 March + the one-off on the 1st.
      expect(
        ev.where((e) => e.kind == CalendarEventKind.reminder).length,
        3 + 1,
      );
      expect(
        ev.where((e) => e.kind == CalendarEventKind.birthday).single.at,
        DateTime(2026, 3, 15),
      );

      final plan = app.plannedNotifications();
      expect(plan, hasLength(2));
      expect(plan[0].at, DateTime(2026, 3, 12, 20));
      expect(plan[0].repeat, Repeat.week);
      expect(plan[0].title, 'Новая серия');
      expect(plan[0].body, 'смотреть');
      expect(plan[1].at, DateTime(2026, 3, 15, 9));
      expect(plan[1].body, contains('Мама'));
      // Scheduled automatically after edits.
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
      expect(services.scheduled, hasLength(2));

      await app.updateSettings(
        v.settings.copyWith(
          notificationTitles: false,
          birthdayReminders: false,
        ),
      );
      final hidden = app.plannedNotifications();
      expect(hidden.single.title, 'Напоминание');
      expect(hidden.single.body, isNot(contains('смотреть')));
      await app.lock();
    });
  });

  group('history', () {
    test('versions are kept, deduplicated, limited and restorable', () async {
      var now = DateTime(2026, 1, 1);
      final (store, v) = await newVault(clock: () => now);
      final n = await note(v, 'Итачи');
      n.text = 'версия 1';
      await v.save(n);
      await v.snapshot(n.clone());
      n.text = 'версия 2';
      await v.save(n);
      now = now.add(const Duration(minutes: 3));
      await v.snapshot(n.clone()); // too soon: skipped
      expect(await v.versions(n.id), hasLength(1));
      now = now.add(const Duration(minutes: 20));
      await v.snapshot(n.clone());
      await v.snapshot(n.clone(), minGap: Duration.zero); // same content
      final vs = await v.versions(n.id);
      expect(vs.map((x) => x.data['text']), ['версия 2', 'версия 1']);

      n.text = 'испорчено';
      await v.save(n);
      await v.restoreVersion(n, vs.last);
      expect(n.text, 'версия 1');
      expect((await v.versions(n.id)).first.data['text'], 'испорчено');

      for (var i = 0; i < 40; i++) {
        now = now.add(const Duration(hours: 1));
        n.text = 'v$i';
        await v.snapshot(n.clone());
      }
      expect(await v.versions(n.id), hasLength(Vault.historyLimit));
      // Fewer kept once the setting says so: the oldest go.
      v.settings = v.settings.copyWith(historyKeep: 5);
      now = now.add(const Duration(hours: 1));
      n.text = 'последняя';
      await v.snapshot(n.clone());
      expect(await v.versions(n.id), hasLength(5));
      expect((await v.versions(n.id)).first.data['text'], 'последняя');

      // Encrypted on disk, removed with the note.
      await v.flush();
      final f = File('${store.historyDir.path}/${n.id}.bin');
      expect(
        String.fromCharCodes(f.readAsBytesSync()).contains('версия'),
        isFalse,
      );
      await v.purge(n.id);
      await v.flush();
      expect(f.existsSync(), isFalse);
    });

    test('restoring drops photos that were deleted since', () async {
      final (_, v) = await newVault();
      final n = await note(v, 'X');
      final f = File('${Directory.systemTemp.path}/hist_img.bin')
        ..writeAsBytesSync([1, 2, 3]);
      final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      n.data['photoId'] = a.id;
      n.sections = [
        Section(title: 'Фото', images: [a.id]),
      ];
      await v.save(n);
      final old = NoteVersion.of(n, DateTime.now());
      await v.removeAttachment(n, a.id);
      await v.restoreVersion(n, old);
      expect(n.data['photoId'], isNull);
      expect(n.sections.single.images, isEmpty);
    });
  });

  group('bank cards', () {
    test('number checks, systems, formatting', () {
      expect(luhnValid('4111 1111 1111 1111'), isTrue);
      expect(luhnValid('4111 1111 1111 1112'), isFalse);
      expect(cardSystem('2200 7000 0000 0000'), 'МИР');
      expect(cardSystem('4276...'), 'Visa');
      expect(cardSystem('5469'), 'Mastercard');
      expect(cardSystem('2221 0000'), 'Mastercard');
      expect(cardSystem('3782 822463 10005'), 'American Express');
      expect(formatCardNumber('4111111111111111'), '4111 1111 1111 1111');
      expect(formatCardNumber('378282246310005'), '3782 822463 10005');
      expect(maskCardNumber('4111111111111234'), '•••• 1234');
      expect(formatExpiry('1227'), '12/27');
      final now = DateTime(2026, 12, 6);
      expect(expiryState('12/26', now), ExpiryState.soon);
      expect(expiryState('11/26', now), ExpiryState.expired);
      expect(expiryState('05/30', now), ExpiryState.valid);
      expect(expiryState('13/30', now), ExpiryState.invalid);
    });

    test(
      'secrets of a card are never searchable or exported unasked',
      () async {
        final (_, v) = await newVault();
        final c = await note(v, 'Зарплатная', template: 'card');
        c.data.addAll({
          'number': '4111111111111234',
          'cvv': '987',
          'pin': '4321',
          'bank': 'Каспи',
        });
        await v.save(c);
        expect(v.search('Каспи'), hasLength(1));
        expect(v.search('987'), isEmpty);
        expect(v.search('4321'), isEmpty);
        expect(v.search('4111'), isEmpty);
        final safe = exportText(c, vault: v, secrets: false);
        expect(safe, contains('•••• 1234'));
        expect(safe, isNot(contains('987')));
        expect(safe, isNot(contains('4321')));
        final full = exportText(c, vault: v);
        expect(full, contains('4111 1111 1111 1234'));
        expect(full, contains('CVV: 987'));
      },
    );
  });

  group('templates', () {
    test('progress moves the status along', () async {
      final (_, v) = await newVault();
      final t = await note(v, 'Наруто', template: 'title');
      t.data['count'] = '3';
      setProgress(t, 1);
      expect(t.data['status'], 'В процессе');
      setProgress(t, 5);
      expect(progressOf(t), (done: 3, total: 3));
      expect(t.data['status'], 'Завершено');
      setProgress(t, 2);
      expect(t.data['status'], 'В процессе');
      setProgress(t, -1);
      expect(t.data.containsKey('progress'), isFalse);
    });

    test('game-only fields are hidden for anime and back', () {
      final f = templateById('title')!.fields;
      bool shows(String key, String kind) =>
          f.firstWhere((x) => x.key == key).appliesTo(kind);
      expect(shows('hours', 'Игра'), isTrue);
      expect(shows('hours', 'Аниме'), isFalse);
      expect(shows('progress', 'Аниме'), isTrue);
      expect(shows('progress', 'Игра'), isFalse);
      expect(shows('genres', ''), isTrue);
    });

    test('tier list items are links, searchable, and counted', () async {
      final (_, v) = await newVault();
      final itachi = await note(v, 'Итачи');
      final tier = await note(v, 'Сила', template: 'tier');
      expect(tierRows(tier).map((r) => r.name), [
        'S+',
        'S',
        'A',
        'B',
        'C',
        'D',
        'E',
        'F',
      ]);
      final rows = tierRows(tier);
      rows
          .firstWhere((r) => r.name == 'S')
          .items
          .add(RankEntry(text: 'Итачи', targetId: itachi.id));
      setTiers(tier, rows, [RankEntry(text: 'Какаши')]);
      await v.save(tier);
      expect(tier.referencedIds, contains(itachi.id));
      expect(v.backlinks(itachi.id).single.id, tier.id);
      expect(v.search('Какаши').single.id, tier.id);
      expect(tierPool(tier).single.text, 'Какаши');
      final text = exportText(tier, vault: v);
      expect(text, contains('S: Итачи'));
      expect(text, contains('Не распределены: Какаши'));
    });
  });

  test('plain text has fields, relations, sections; links unwrapped', () async {
    final (_, v) = await newVault();
    final clan = await note(v, 'Клан Учиха', template: 'group');
    final c = await note(v, 'Итачи', template: 'character');
    c.data['role'] = 'Антигерой';
    c.sections = [
      Section(title: 'Способности', text: 'Гендзюцу, как у [[Клан Учиха]]'),
      Section(title: 'Пусто'),
    ];
    await v.save(c);
    await v.addRelation(c, 'member', clan, note: 'бывший');
    final t = exportText(c, vault: v);
    expect(t, startsWith('Итачи'));
    expect(t, contains('Роль: Антигерой'));
    expect(t, contains('Состоит в: Клан Учиха (бывший)'));
    expect(t, contains('СПОСОБНОСТИ\nГендзюцу, как у Клан Учиха'));
    expect(t, isNot(contains('[[')));
    expect(t, isNot(contains('ПУСТО')));
  });

  test('statistics', () async {
    final (_, v) = await newVault();
    Future<void> title(
      String kind,
      String status,
      int rating,
      List<String> g, {
      String count = '',
      int? progress,
      String hours = '',
    }) async {
      final t = await note(v, '$kind $rating', template: 'title');
      t.data.addAll({
        'kind': kind,
        'status': status,
        'rating': rating,
        'genres': g,
        'count': count,
        'hours': hours,
      });
      if (progress != null) t.data['progress'] = progress;
      await v.save(t);
    }

    await title('Аниме', 'Завершено', 9, ['Экшен', 'Драма'], count: '24');
    await title('Аниме', 'В процессе', 7, ['Экшен'], count: '12', progress: 5);
    await title('Игра', 'Завершено', 10, ['Экшен'], hours: '120');
    await note(v, 'Итачи', template: 'character');
    final s = computeStats(v);
    expect(s.titles, 3);
    expect(s.byKind, {'Аниме': 2, 'Игра': 1});
    expect(s.avgRating['Аниме'], 8);
    expect(
      s.genres.first,
      isA<MapEntry<String, int>>().having((e) => e.key, 'key', 'Экшен'),
    );
    expect(s.episodes, 24 + 5);
    expect(s.gameHours, 120);
    expect(s.characters, 1);
    expect(s.best.first.rating, 10);
  });

  test('old "no screenshots" switch is migrated', () {
    expect(
      AppSettings.fromJson({'secureScreen': false}).secureMode,
      SecureMode.off,
    );
    expect(
      AppSettings.fromJson({'secureScreen': true}).secureMode,
      SecureMode.sensitive,
    );
    expect(AppSettings.fromJson({}).secureMode, SecureMode.sensitive);
    final s = const AppSettings().copyWith(
      secureMode: SecureMode.always,
      accent: 1,
    );
    final back = AppSettings.fromJson(s.toJson());
    expect(back.secureMode, SecureMode.always);
    expect(back.accent, 1);
  });

  group('app', () {
    test('screenshots blocked only on secret screens', () async {
      final dir = await tempDir();
      final services = FakeServices(dir);
      final app = AppState(
        services,
        iterations: testIterations,
        autoBackupAllowed: false,
      );
      await app.init(root: dir);
      expect(services.secure, isTrue); // lock screen
      await app.setup('pw');
      expect(services.secure, isFalse);
      app.holdSecure();
      await pumpEventQueue();
      expect(services.secure, isTrue);
      app.releaseSecure();
      await pumpEventQueue();
      expect(services.secure, isFalse);
      // Android made the window anew (blocked) while the app went on.
      services.secure = true;
      app.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(services.secure, isFalse);
      await app.updateSettings(
        app.vault.settings.copyWith(secureMode: SecureMode.always),
      );
      expect(services.secure, isTrue);
      await app.updateSettings(
        app.vault.settings.copyWith(secureMode: SecureMode.off),
      );
      app.holdSecure();
      await pumpEventQueue();
      expect(services.secure, isFalse);
      await app.lock();
    });

    test('automatic backup: on schedule, keeps the newest N', () async {
      var now = DateTime(2026, 1, 1, 10);
      final dir = await tempDir();
      final services = FakeServices(dir);
      final app = AppState(
        services,
        iterations: testIterations,
        clock: () => now,
      );
      await app.init(root: dir);
      await app.setup('pw');
      await pumpEventQueue();
      while (app.backupRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await app.autoBackups(), hasLength(1)); // first unlock
      expect(await app.maybeAutoBackup(), isNull); // not due yet
      await app.updateSettings(app.vault.settings.copyWith(autoBackupKeep: 2));
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(days: 8));
        expect(await app.maybeAutoBackup(), isNotNull);
      }
      final files = await app.autoBackups();
      expect(files, hasLength(2));
      expect(files.first.path, contains('2026-01-25'));
      expect(
        Directory('${dir.path}/backups')
            .listSync()
            .where((e) => e.path.endsWith('.part')),
        isEmpty,
      );
      // A copy restores.
      final n = await note(app.vault, 'в копии');
      await app.vault.flush();
      final f = (await app.maybeAutoBackup(force: true))!;
      await app.vault.purge(n.id);
      await app.restoreBackup(f, 'pw');
      await app.unlock('pw');
      expect(app.vault.all.map((x) => x.title), contains('в копии'));
      await app.lock();
    });
  });
}
