// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
// Renders real screenshots with real fonts (not part of the normal test run):
//   flutter test test_screens/screens_test.dart
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/updates.dart';
import 'package:notty/ui/navigation.dart' show openNode;
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/screens/criteria_settings_screen.dart';
import 'package:notty/data/family.dart';
import 'package:notty/ui/screens/tree_screen.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/smart.dart';
import 'package:notty/data/world_map.dart';
import 'package:notty/ui/widgets/world_map.dart';
import 'package:notty/ui/screens/compare_screen.dart';
import 'package:notty/ui/screens/own_templates_screen.dart';
import 'package:notty/ui/screens/timeline_screen.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/widgets/toasts.dart';
import 'package:notty/ui/screens/settings_screen.dart'
    show SettingsScreen, createLinkedSample, createSamples;

import 'package:notty/ui/theme.dart';

import 'package:notty/data/shikimori.dart';
import 'package:notty/ui/shikimori_import.dart';

import '../test/fakes.dart';
import '../tool/kaguya_pack_test.dart' show buildKaguya;

const out = String.fromEnvironment('OUT', defaultValue: 'build/screens');

Future<void> loadFonts() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter'}/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      final bytes = File('$dir/$f').readAsBytesSync();
      l.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await l.load();
  }

  await load('Roboto', [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 500));
  final rv = tester.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    // The view's layer already scales by devicePixelRatio: grab physical pixels.
    final size = tester.view.physicalSize;
    final img = await layer.toImage(Offset.zero & size, pixelRatio: 1.0);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(out).createSync(recursive: true);
    File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('screens', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await shot(tester, '01_setup');
    await setupVault(tester);
    final v = app.vault;
    Future<Node> f(
      String t, {
      String? e,
      int? c,
      String? pw,
      String? parent,
      bool star = false,
    }) async {
      final n = await io(
        tester,
        () => v.createFolder(parent, t, emblem: e, color: c),
      );
      if (pw != null) {
        n.data['lock'] = (await tester.runAsync(
          () => PasswordHash.create(pw),
        ))!;
        await io(tester, () => v.save(n));
      }
      if (star) await io(tester, () => v.toggleStar(n.id));
      return n;
    }

    await f('1 Games', e: 'game', star: true);
    await f('1 Self', star: true);
    await f('Hobby', star: true);
    await f('Islam', e: 'mosque', star: true);
    await f('Koran', star: true);
    await f('Mine', e: 'search', pw: '1', star: true);
    await f('MINE', e: 'gem', c: 0xFFFFA726, pw: '1');
    await f('Money', e: 'money', pw: '1', star: true);
    final anime = await f('Аниме', e: 'anime', c: 0xFFF48FB1);
    await f('Crypto', e: 'crypto');
    await f('English', e: 'chat', c: 0xFF84FFDB);
    await f('Рецепты', e: 'food');
    final acc = await io(
      tester,
      () => v.createNode(NodeType.account, null, title: 'Mail.ru'),
    );
    acc.data.addAll({
      'login': 'zh.user',
      'email': 'user@mail.ru',
      'password': 'Xk9#mQ2!vL7@',
    });
    acc.extraFields = [ExtraField(label: 'PIN', value: '1234', secret: true)];
    await io(tester, () => v.save(acc));
    final p = await io(
      tester,
      () => v.createNode(NodeType.person, null, title: 'Асхат'),
    );
    p.data.addAll({
      'relation': 'друг со школы',
      'birthday': '1998-12-08',
      'phone': '+7 706 645 1301',
    });
    p.entries = [
      TimelineEntry(
        date: DateTime(2026, 11, 2),
        text: 'Одолжил 5000, обещал вернуть до НГ',
      ),
      TimelineEntry(date: DateTime(2026, 6, 14), text: 'Любит плов и Dota 2'),
    ];
    await io(tester, () => v.save(p));
    final cl = await io(
      tester,
      () => v.createNode(NodeType.checklist, null, title: 'Купить'),
    );
    cl.items = [
      ChecklistItem(text: 'Молоко', done: true),
      ChecklistItem(text: 'Хлеб'),
    ];
    await io(tester, () => v.save(cl));
    final note = await io(
      tester,
      () => v.createNode(NodeType.note, null, title: 'Izi'),
    );
    note.text = '10 100\n50 50\n500 10';
    await io(tester, () => v.save(note));
    await io(tester, () => v.createNode(NodeType.note, null));

    Future<Node> title(
      String t,
      String kind,
      List<String> g,
      int r,
      String st,
    ) async {
      final n = await io(
        tester,
        () =>
            v.createNode(NodeType.note, anime.id, title: t, template: 'title'),
      );
      n.data.addAll({
        'kind': kind,
        'genres': g,
        'rating': r,
        'status': st,
        'year': '2013',
      });
      await io(tester, () => v.save(n));
      return n;
    }

    final aot = await title(
      'Атака титанов',
      'Аниме',
      ['Экшен', 'Драма'],
      9,
      'Завершено',
    );
    final dn = await title(
      'Тетрадь смерти',
      'Аниме',
      ['Психология', 'Детектив'],
      10,
      'Завершено',
    );
    await title(
      'Клинок, рассекающий демонов',
      'Аниме',
      ['Экшен', 'Сёнэн'],
      8,
      'В процессе',
    );
    await title(
      'Divinity: Original Sin 2',
      'Игра',
      ['Фэнтези'],
      10,
      'Завершено',
    );
    final ch = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        anime.id,
        title: 'Леви Аккерман',
        template: 'character',
      ),
    );
    ch.data.addAll({
      'sourceId': aot.id,
      'role': 'Второстепенный',
      'rating': 10,
      'traits': ['Сильный', 'Любимый'],
    });
    final secs = ch.sections;
    secs[1].text = 'Холодный, чистоплотный, заботится о своих';
    secs[2].text = 'Лучший боец разведкорпуса, мастер УПМ';
    ch.sections = secs;
    final eren = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        anime.id,
        title: 'Эрен Йегер',
        template: 'character',
      ),
    );
    eren.data.addAll({
      'sourceId': aot.id,
      'role': 'Главный герой',
      'rating': 8,
    });
    await io(tester, () => v.save(eren));
    await io(tester, () => v.save(ch));
    final top = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        anime.id,
        title: 'Топ аниме',
        template: 'top',
      ),
    );
    top.data.addAll({
      'category': 'Аниме',
      'ranking': [
        RankEntry(
          text: 'Тетрадь смерти',
          targetId: dn.id,
          comment: 'гениальная игра умов',
        ).toJson(),
        RankEntry(text: 'Атака титанов', targetId: aot.id).toJson(),
        RankEntry(text: 'Стальной алхимик').toJson(),
        RankEntry(text: 'Ванпанчмен', comment: 'просто смешно').toJson(),
      ],
    });
    await io(tester, () => v.save(top));
    await tester.pumpAndSettle();
    await shot(tester, '02_home');

    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await shot(tester, '03_create');
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
    await shot(tester, '03_create_more');
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 100));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Аниме'));
    await tester.pumpAndSettle();
    await shot(tester, '04_folder');

    Future<void> open(String t, String name, {double scroll = 0}) async {
      await tester.tap(find.text(t).first);
      await pumpIo(tester);
      await tester.pumpAndSettle();
      await shot(tester, name);
      if (scroll > 0) {
        await tester.drag(find.byType(ListView).first, Offset(0, -scroll));
        await tester.pumpAndSettle();
        await shot(tester, '${name}_more');
      }
      await tester.binding.handlePopRoute();
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await open('Атака титанов', '05_title', scroll: 900);
    await open('Топ аниме', '06_top');
    await open('Леви Аккерман', '07_character', scroll: 500);
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await open('Mail.ru', '08_account');
    await open('Асхат', '09_person');

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await shot(tester, '10_drawer');
  });

  testWidgets('family tree', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final folder = await io(
      tester,
      () => v.createNode(NodeType.folder, null, title: 'Наруто'),
    );
    var color = 0x5D4037;
    Future<Node> ch(String t, String g, {bool photo = true}) => io(
      tester,
      () async {
        final n = await v.createNode(
          NodeType.note,
          folder.id,
          title: t,
          template: 'character',
        );
        n.data['gender'] = g == 'm' ? 'Мужской' : 'Женский';
        if (photo) {
          color = (color * 7 + 0x2F4F1F) & 0xFFFFFF;
          final f = await writeImage('${services.root.path}/$t.bmp', color);
          final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
          n.data['photoId'] = a.id;
        }
        await v.save(n);
        return n;
      },
    );
    Future<Node> clan(String t) => io(tester, () async {
      final n = await v.createNode(
        NodeType.note,
        folder.id,
        title: t,
        template: 'group',
      );
      n.data['kind'] = 'Клан';
      await v.save(n);
      return n;
    });
    Future<void> rel(Node a, String type, Node b) =>
        io(tester, () => v.addRelation(a, type, b));
    final uzumaki = await clan('Узумаки');
    final hyuga = await clan('Хьюга');
    final minato = await ch('Минато Намиказе', 'm');
    final kushina = await ch('Кушина Узумаки', 'f');
    final naruto = await ch('Наруто Узумаки', 'm');
    final hinata = await ch('Хината Хьюга', 'f');
    final hiashi = await ch('Хиаши Хьюга', 'm');
    final hizashi = await ch('Хизаши Хьюга', 'm', photo: false);
    final neji = await ch('Неджи Хьюга', 'm');
    final hanabi = await ch('Ханаби Хьюга', 'f');
    final boruto = await ch('Боруто Узумаки', 'm');
    final himawari = await ch('Химавари Узумаки', 'f');
    final jiraiya = await ch('Джирайя', 'm');
    final kakashi = await ch('Какаши Хатаке', 'm');
    for (final n in [kushina, naruto, boruto, himawari]) {
      await rel(n, 'member', uzumaki);
    }
    for (final n in [hinata, hiashi, hizashi, neji, hanabi]) {
      await rel(n, 'member', hyuga);
    }
    await rel(minato, 'spouse', kushina);
    await rel(naruto, 'parent', minato);
    await rel(naruto, 'parent', kushina);
    await rel(naruto, 'spouse', hinata);
    await rel(hinata, 'parent', hiashi);
    await rel(hanabi, 'parent', hiashi);
    await rel(hiashi, 'sibling', hizashi);
    await rel(neji, 'parent', hizashi);
    for (final c in [boruto, himawari]) {
      await rel(c, 'parent', naruto);
      await rel(c, 'parent', hinata);
    }
    await rel(minato, 'mentor', jiraiya);
    await rel(naruto, 'mentor', jiraiya);
    await rel(minato, 'student', kakashi);
    await rel(naruto, 'mentor', kakashi);
    await rel(boruto, 'mentor', naruto);
    await tester.pumpAndSettle();

    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    unawaited(openTree(tester.element(find.byType(Scaffold).first), boruto));
    await settle();
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    await shot(tester, '60_tree_family');
    await tester.tap(find.byKey(Key('tree_${hinata.id}')));
    await settle();
    await shot(tester, '61_tree_menu');
    await settle();
    await tester.tap(find.byKey(const Key('treeOwnFamily')));
    await settle();
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    await shot(tester, '62_tree_hyuga');
    await tester.tap(find.byKey(const Key('treeKind')));
    await settle();
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    await shot(tester, '63_tree_mentors');
    expect(TreeKind.values, hasLength(2));
    await tester.binding.handlePopRoute();
    await settle();

    // The folder as a universe.
    folder.data['universe'] = true;
    await io(tester, () => v.save(folder));
    Future<Node> title(String t, String kind, String year, String status) =>
        io(tester, () async {
          final n = await v.createNode(
            NodeType.note,
            folder.id,
            title: t,
            template: 'title',
          );
          n.data.addAll({'kind': kind, 'year': year, 'status': status});
          await v.save(n);
          return n;
        });
    await title('Наруто', 'Манга', '1999', 'Завершено');
    await title('Наруто', 'Аниме', '2002', 'Завершено');
    await title('Наруто: Ураганные хроники', 'Аниме', '2007', 'Смотрю');
    await title('Последний: Наруто', 'Фильм', '2014', '');
    await title('Боруто', 'Аниме', '2017', '');
    final konoha = await clan('Коноха');
    konoha.data['kind'] = 'Деревня / страна';
    await io(tester, () => v.save(konoha));
    final anbu = await clan('АНБУ');
    anbu.data['kind'] = 'Организация';
    await io(tester, () => v.save(anbu));
    await rel(anbu, 'partOf', konoha);
    await rel(uzumaki, 'partOf', konoha);
    await rel(hyuga, 'partOf', konoha);
    await rel(anbu, 'hasMember', kakashi);
    await rel(anbu, 'leader', kakashi);
    await tester.tap(find.text('Наруто').first);
    await settle();
    await shot(tester, '64_universe');
    await tester.tap(find.byKey(const Key('universeOrgs')));
    await settle();
    await shot(tester, '65_universe_orgs');
    await tester.binding.handlePopRoute();
    await settle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), anbu));
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle();
    await shot(tester, '66_org_hub');
  });

  testWidgets('events and timeline', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final folder = await io(
      tester,
      () => v.createNode(NodeType.folder, null, title: 'Мир'),
    );
    var color = 0x5D4037;
    Future<Node> make(String t, String tpl, [Map<String, dynamic>? d]) => io(
      tester,
      () async {
        final n = await v.createNode(
          NodeType.note,
          folder.id,
          title: t,
          template: tpl,
        );
        if (d != null) n.data.addAll(d);
        if (tpl == 'character') {
          color = (color * 7 + 0x2F4F1F) & 0xFFFFFF;
          final f = await writeImage('${services.root.path}/$t.bmp', color);
          final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
          n.data['photoId'] = a.id;
        }
        await v.save(n);
        return n;
      },
    );
    Future<void> join(Node e, Node c, int side, [String role = '']) =>
        io(tester, () async {
          final r = await v.addRelation(e, 'participant', c);
          await v.updateRelation(e.id, r!.id, (x) {
            x.side = side;
            x.role = role;
          });
        });
    final hero = await make('Рэн', 'character');
    final rival = await make('Кайто', 'character');
    final boss = await make('Тёмный лорд', 'character');
    final ally = await make('Мия', 'character');
    final exam = await make('Вступительный экзамен', 'event', {
      'kind': 'Экзамен / турнир',
      'when': 'серия 2',
      'order': '2',
    });
    final duel = await make('Дуэль на крыше', 'event', {
      'kind': 'Битва',
      'when': 'серия 7',
      'order': '7',
      'outcome': 'side2',
    });
    final war = await make('Битва за столицу', 'event', {
      'kind': 'Война',
      'when': 'серия 24',
      'order': '24',
      'outcome': 'side1',
    });
    final death = await make('Гибель Мии', 'event', {
      'kind': 'Смерть',
      'when': 'серия 23',
      'order': '23',
    });
    await join(exam, hero, 1, 'прошёл');
    await join(exam, rival, 1, 'победитель');
    await join(duel, hero, 1, 'ранен');
    await join(duel, rival, 2);
    await join(war, hero, 1, 'MVP');
    await join(war, rival, 1);
    await join(war, ally, 1);
    await join(war, boss, 2, 'погиб');
    await join(death, ally, 1);
    await join(death, boss, 2);
    hero.milestones = [
      Milestone(when: '12 лет', text: 'начал обучение'),
      Milestone(when: '16 лет', text: 'пробудил силу'),
    ];
    await io(tester, () => v.save(hero));
    await tester.pumpAndSettle();

    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    unawaited(openNode(tester.element(find.byType(Scaffold).first), war));
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
    await settle();
    await shot(tester, '67_event_battle');
    await tester.binding.handlePopRoute();
    await settle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), hero));
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await settle();
    await shot(tester, '68_character_events');
    await tester.binding.handlePopRoute();
    await settle();
    unawaited(
      openTimeline(tester.element(find.byType(Scaffold).first), folder),
    );
    await settle();
    await shot(tester, '69_timeline');
  });

  testWidgets('episodes and forms', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Длинный сериал',
        template: 'title',
      );
      n.data.addAll({'kind': 'Аниме', 'count': 120, 'status': 'В процессе'});
      var day = DateTime(2026, 12, 1);
      for (final step in [3, 5, 9, 12, 14, 18, 23, 27]) {
        episodeClock = () => day;
        advanceProgress(n, step);
        day = day.add(const Duration(days: 1));
      }
      episodeClock = DateTime.now;
      const rates = {1: 7, 2: 6, 3: 9, 5: 4, 7: 8, 8: 10, 11: 5, 12: 9, 20: 8};
      for (final e in rates.entries) {
        n.setEpisode(e.key, EpisodeMark(rating: e.value));
      }
      n.setEpisode(8, EpisodeMark(rating: 10, note: 'лучший бой'));
      markFillers(n, 15, 17, true);
      await v.save(n);
      return n;
    });
    final c = await io(tester, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Герой',
        template: 'character',
      );
      n.data['aliases'] = ['Белый клинок', 'Тень'];
      n.forms = [
        PowerForm(name: 'База', level: 3),
        PowerForm(name: 'Пробуждение', level: 6, when: 'серия 40'),
        PowerForm(
          name: 'Истинная форма',
          level: 9,
          when: 'серия 110',
          note: 'скорость и регенерация',
        ),
      ];
      await v.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await settle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('episodeGrid')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await settle();
    await shot(tester, '70_episodes');
    await tester.binding.handlePopRoute();
    await settle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), c));
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await settle();
    await shot(tester, '71_forms');
  });

  testWidgets('smart folder and compare', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    var color = 0x5D4037;
    Future<Node> make(String t, String tpl, Map<String, dynamic> d) =>
        io(tester, () async {
          final n = await v.createNode(
            NodeType.note,
            null,
            title: t,
            template: tpl,
          );
          n.data.addAll(d);
          color = (color * 7 + 0x2F4F1F) & 0xFFFFFF;
          final f = await writeImage('${services.root.path}/$t.bmp', color);
          final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
          n.data['photoId'] = a.id;
          await v.save(n);
          return n;
        });
    for (final (t, r, g) in [
      ('Тихий берег', 9, 'Драма'),
      ('Письма осени', 8, 'Драма'),
      ('Последний поезд', 10, 'Драма'),
      ('Смешной клуб', 9, 'Комедия'),
      ('Серый город', 6, 'Драма'),
    ]) {
      await make(t, 'title', {
        'kind': 'Аниме',
        'rating': r,
        'genres': [g],
      });
    }
    final smart = await io(tester, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Драмы от 8',
        template: 'smart',
      );
      n.rule = SmartRule(
        template: 'title',
        fields: {'genres': 'Драма'},
        minRating: 8,
      );
      await v.save(n);
      return n;
    });
    final a = await make('Рэн', 'character', {
      'rating': 9,
      'role': 'Главный герой',
      'age': '17',
    });
    final b = await make('Кайто', 'character', {
      'rating': 7,
      'role': 'Антигерой',
      'age': '19',
    });
    a.forms = [
      PowerForm(name: 'База', level: 4),
      PowerForm(name: 'Пробуждение', level: 8),
    ];
    b.forms = [PowerForm(name: 'Тёмная форма', level: 9)];
    await io(tester, () => v.save(a));
    await io(tester, () => v.save(b));
    await tester.pumpAndSettle();
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    unawaited(openNode(tester.element(find.byType(Scaffold).first), smart));
    await settle();
    await shot(tester, '72_smart_folder');
    await tester.tap(find.byKey(const Key('smartEdit')));
    await settle();
    await shot(tester, '73_smart_rule');
    await tester.binding.handlePopRoute();
    await settle();
    await tester.binding.handlePopRoute();
    await settle();
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => CompareScreen(ids: [a.id, b.id])),
      ),
    );
    await settle();
    await shot(tester, '74_compare');
  });

  testWidgets('section blocks', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final n = await io(tester, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Рэн',
        template: 'character',
      );
      final f1 = await writeImage('${services.root.path}/a.bmp', 0x6A1B9A);
      final f2 = await writeImage('${services.root.path}/b.bmp', 0x00897B);
      final a1 = await v.addFileAttachment(n, f1, kind: AttachmentKind.image);
      final a2 = await v.addFileAttachment(n, f2, kind: AttachmentKind.image);
      final sec = Section(title: 'История');
      sec.blocks = [
        Block(text: 'Вырос в горной деревне, рано остался без семьи.'),
        Block(
          kind: BlockKind.image,
          ref: a1.id,
          width: 0.55,
          align: 'right',
          text: 'В детстве',
        ),
        Block(text: 'В шестнадцать ушёл учиться у странствующего мастера.'),
        Block(kind: BlockKind.image, ref: a2.id, width: 1),
        Block(
          kind: BlockKind.toggle,
          ref: 'Спойлер: финал',
          text: 'Становится главой ордена.',
        ),
      ];
      n.sections = [sec];
      await v.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
    await settle();
    await tester.tap(find.byIcon(Icons.visibility));
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle();
    await shot(tester, '75_blocks_view');
    await tester.tap(find.byIcon(Icons.edit).first);
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1500));
    await settle();
    await shot(tester, '76_blocks_edit');
  });

  testWidgets('own templates and cards', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    const wine = NoteTemplate(
      id: 'u_wine',
      name: 'Вино',
      titleHint: 'Вино',
      contentHint: 'Заметки',
      emblem: 'heart',
      color: 0xFFEF5350,
      fields: [
        TemplateField('f1', 'Страна', FieldKind.text),
        TemplateField(
          'f2',
          'Цвет',
          FieldKind.choice,
          options: ['Красное', 'Белое', 'Розовое'],
        ),
        TemplateField('f3', 'Оценка', FieldKind.rating),
        TemplateField('f4', 'К чему подходит', FieldKind.tags),
      ],
    );
    final card = await io(tester, () async {
      await v.saveOwnTemplates([wine]);
      final w = await v.createNode(
        NodeType.note,
        null,
        title: 'Кьянти',
        template: 'u_wine',
      );
      w.data.addAll({
        'f1': 'Италия',
        'f2': 'Красное',
        'rating': 8,
        'f3': 8,
        'f4': ['Паста', 'Сыр'],
      });
      await v.save(w);
      final c = await v.createNode(
        NodeType.note,
        null,
        title: 'Kaspi Gold',
        template: 'card',
      );
      c.data.addAll({
        'bank': 'Kaspi',
        'number': '4400430212345679',
        'expiry': '08/29',
        'holder': 'ALI KHAN',
      });
      await v.save(c);
      return c;
    });
    await tester.pumpAndSettle();
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(editOwnTemplate(ctx, wine));
    await settle();
    await shot(tester, '77_own_template');
    Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
    await settle();
    unawaited(openNode(ctx, v.all.firstWhere((n) => n.title == 'Кьянти')));
    await settle();
    await shot(tester, '78_own_template_note');
    Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
    await settle();
    unawaited(openNode(ctx, card));
    await settle();
    await shot(tester, '79_card_colors');
  });

  testWidgets('world map', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final map = await io(tester, () async {
      final f = await _mapPicture('${services.root.path}/map.bmp');
      final w = await v.createNode(NodeType.folder, null, title: 'Мир');
      final map = await v.createNode(
        NodeType.note,
        w.id,
        title: 'Континент',
        template: 'map',
      );
      final a = await v.addFileAttachment(map, f, kind: AttachmentKind.image);
      map.data['mapImage'] = a.id;
      map.data['mapRatio'] = 360 / 260;
      final pins = <MapPin>[];
      for (final (name, tpl, x, y) in [
        ('Столица', 'location', 0.30, 0.42),
        ('Северная крепость', 'location', 0.36, 0.17),
        ('Лес духов', 'location', 0.22, 0.66),
        ('Порт', 'location', 0.72, 0.58),
        ('Битва у реки', 'event', 0.50, 0.40),
      ]) {
        final n = await v.createNode(
          NodeType.note,
          w.id,
          title: name,
          template: tpl,
        );
        pins.add(MapPin(x: x, y: y, target: n.id));
      }
      pins.add(MapPin(x: 0.84, y: 0.25, label: 'Драконьи горы'));
      map.pins = pins;
      await v.save(map);
      return map;
    });
    await tester.pumpAndSettle();
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(openNode(ctx, map));
    await settle();
    await shot(tester, '80_map_note');
    unawaited(openMap(ctx, map));
    await settle();
    await tester.tap(find.byKey(const Key('mapEdit')));
    await settle();
    await shot(tester, '81_map_screen');
  });

  testWidgets('linked universe', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () => createLinkedSample(v, null));
    final itachi = v.all.firstWhere((n) => n.title == 'Итачи Учиха');
    final pics = <String>[];
    for (final (i, c) in [0x37474F, 0xB71C1C, 0x4A148C, 0x1B5E20].indexed) {
      final a = await io(tester, () async {
        final f = await writeImage(
          '${services.root.path}/itachi$i.bmp',
          c,
          width: i == 1 ? 420 : 240,
          height: i == 1 ? 260 : 320,
        );
        return v.addFileAttachment(itachi, f, kind: AttachmentKind.image);
      });
      pics.add(a.id);
    }
    itachi.gallery = pics;
    await io(tester, () => v.save(itachi));
    final card = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Зарплатная',
        template: 'card',
      ),
    );
    card.data.addAll({
      'bank': 'Т-Банк',
      'number': '2200700123456789',
      'expiry': '08/29',
      'holder': 'IVAN PETROV',
      'cvv': '123',
    });
    await io(tester, () => v.save(card));
    await tester.pumpAndSettle();

    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await settle();
    }

    Future<void> drawer(String item) async {
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await settle();
    }

    await tester.tap(find.text('Зарплатная'));
    await settle();
    await shot(tester, '18_card');
    await back();

    await tester.tap(find.text('Наруто'));
    await settle();
    await shot(tester, '11_naruto_folder');
    await tester.longPress(find.text('Итачи Учиха'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_move')));
    await tester.pumpAndSettle();
    await shot(tester, '26_move');
    await tester.enterText(find.byKey(const Key('folderSearch')), 'а');
    await tester.pumpAndSettle();
    await shot(tester, '26_move_search');
    await tester.tap(find.text('ОТМЕНА'));
    await tester.pumpAndSettle();
    {
      final from = tester.getCenter(find.text('Итачи Учиха'));
      final to = tester.getCenter(find.text('Саске Учиха'));
      final g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 700));
      for (var k = 1; k <= 10; k++) {
        await g.moveTo(Offset.lerp(from, to, k / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await shot(tester, '27_dragging');
      await g.up();
      await settle();
      await shot(tester, '27_drop');
      await tester.tap(find.byKey(const Key('action_cancel')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Итачи Учиха'));
    await settle();
    await shot(tester, '12_itachi');
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    await shot(tester, '12_itachi_rating');
    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сведения'));
    await settle();
    await shot(tester, '12_itachi_info');
    await tester.tap(find.text('ЗАКРЫТЬ'));
    await tester.pumpAndSettle();
    await io(tester, () async {
      final naruto = v.all.firstWhere(
        (n) => n.title == 'Наруто' && n.template?.id == 'title',
      );
      naruto.data['franchise'] = 'Наруто';
      await v.save(naruto);
      for (final (t, g, k) in [
        ('Боруто', 'Наруто', 'Аниме'),
        ('Наруто: Ураганные хроники', 'Наруто', 'Аниме'),
        ('Реинкарнация безработного', 'Mushoku Tensei', 'Аниме'),
        ('Mushoku Tensei (ранобэ)', 'Mushoku Tensei', 'Книга'),
        ('Ведьмак 3', 'Ведьмак', 'Игра'),
        ('Ведьмак (сериал)', 'Ведьмак', 'Сериал'),
        ('Hollow Knight', '', 'Игра'),
      ]) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: t,
          template: 'title',
        );
        n.data['kind'] = k;
        if (g.isNotEmpty) n.data['franchise'] = g;
        await v.save(n);
      }
    });
    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pick_sourceId')));
    await tester.tap(find.byKey(const Key('pick_sourceId')));
    await tester.pumpAndSettle();
    await shot(tester, '12_itachi_titles');
    await tester.drag(
      find.byKey(const Key('titleGroup_all')),
      const Offset(-400, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('titleGroup_Наруто')));
    await tester.pumpAndSettle();
    await shot(tester, '12_itachi_titles_group');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    await shot(tester, '12_itachi_more');
    await tester.tap(find.byKey(const Key('plainToggle')));
    await tester.pumpAndSettle();
    await shot(tester, '17_plain');
    await tester.tap(find.byKey(const Key('plainToggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Граф связей'));
    await settle();
    await shot(tester, '13_graph');
    await tester.tap(find.byKey(const Key('graphFilter')));
    await tester.pumpAndSettle();
    await shot(tester, '13b_graph_filter');
    await tester.tap(find.byKey(const Key('gOk')));
    await settle();
    await tester.tap(find.byKey(const Key('treeToggle')));
    await settle();
    await shot(tester, '14_tree');
    await back();
    await back();
    await tester.tap(find.text('Акацуки'));
    await settle();
    await shot(tester, '15_akatsuki');
    await back();
    final tier = v.all.firstWhere((n) => n.template?.id == 'tier');
    await tester.tap(find.text(tier.title));
    await settle();
    await shot(tester, '16_tier');
    await back();
    // Waifus: criteria by type, tier list by mark and thresholds.
    await io(tester, () async {
      Future<Node> w(String t, Map<String, dynamic> d) async {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: t,
          template: 'character',
        );
        n.data.addAll({
          'traits': ['Вайфу'],
          ...d,
        });
        await v.save(n);
        return n;
      }

      await w('Хината', {
        'rating': 10,
        'archetype': ['Кудэрэ'],
        'ratings': {'Лицо': 9, 'Фигура': 9, 'Характер': 10, 'Голос': 9},
      });
      await w('Сильфи', {
        'archetype': ['Уютная'],
        'ratings': {
          'Лицо': 8,
          'Фигура': 7,
          'Стиль': 8,
          'Характер': 10,
          'Голос': 9,
          'Обаяние': 9,
          'Отношения': 10,
          'Уют': 10,
          'Забота': 10,
        },
      });
      await w('Эрис', {
        'rating': 8,
        'archetype': ['Боевая подруга'],
      });
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Лучшие вайфу',
        template: 'tier',
      );
      t.data['tierTag'] = 'Вайфу';
      final rows = tierRows(t);
      const mins = {'S+': 9.5, 'S': 9.0, 'A': 8.2, 'B': 7.0};
      for (final r in rows) {
        r.min = mins[r.name];
      }
      setTiers(t, rows, const []);
      await v.save(t);
    });
    await settle();
    final sylphie = v.all.firstWhere((n) => n.title == 'Сильфи');
    unawaited(openNode(tester.element(find.byType(Scaffold).first), sylphie));
    await settle();
    await tester.ensureVisible(find.byKey(const Key('criteriaToggle')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -60));
    await tester.pumpAndSettle();
    await shot(tester, '30_waifu');
    await back();
    final wt = v.all.firstWhere((n) => n.title == 'Лучшие вайфу');
    unawaited(openNode(tester.element(find.byType(Scaffold).first), wt));
    await settle();
    await tester.ensureVisible(find.byKey(const Key('tierAuto')));
    await tester.pumpAndSettle();
    await shot(tester, '31_tier_auto');
    await tester.tap(find.byKey(const Key('tierAuto')));
    await tester.pumpAndSettle();
    await shot(tester, '32_tier_dialog');
    await tester.tap(find.byKey(const Key('tierAutoOk')));
    await settle();
    await back();
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(builder: (_) => const CriteriaSettingsScreen()),
      ),
    );
    await settle();
    await shot(tester, '33_criteria_settings');
    await back();
    // Batch 1: home filter by mark, mass edit, share sheet.
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .popUntil((r) => r.isFirst);
    await settle();
    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('facet_Вайфу')),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('facet_Вайфу')));
    await tester.pumpAndSettle();
    await shot(tester, '50_filter_sheet');
    await tester.tap(find.byKey(const Key('filterDone')));
    await tester.pumpAndSettle();
    await shot(tester, '51_home_waifus');
    await tester.longPress(find.text('Хината'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Эрис'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('massEdit')));
    await tester.pumpAndSettle();
    await shot(tester, '52_mass_edit');
    await tester.tap(find.byKey(const Key('mass_archetype')));
    await tester.pumpAndSettle();
    await shot(tester, '53_mass_tags');
    await back();
    await back();
    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filterReset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filterDone')));
    await tester.pumpAndSettle();
    unawaited(
      receiveShared(
        tester.element(find.byType(Scaffold).first),
        const SharedData(text: 'https://ranobes.example/mushoku/12'),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, '54_share_in');
    await back();
    Toasts.instance.show(
      'Сохранено «sylphie.jpg»\nГде: Галерея, альбом «Notty»',
    );
    await tester.pump(const Duration(milliseconds: 600));
    Toasts.instance.show('Перемещено');
    await tester.pump(const Duration(milliseconds: 600));
    Toasts.instance.show('Изменено: 2', action: ToastAction('ОТМЕНИТЬ', () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await shot(tester, '55_toasts');
    Toasts.instance.clear();
    await tester.pumpAndSettle();
    final top = await io(
      tester,
      () =>
          v.createNode(NodeType.note, null, title: 'Мой топ', template: 'top'),
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), top));
    await settle();
    await tester.ensureVisible(find.byKey(const Key('addPlaceFromNote')));
    await tester.tap(find.byKey(const Key('addPlaceFromNote')));
    await tester.pumpAndSettle();
    final rows = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byWidgetPredicate(
        (w) =>
            w is ListTile &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('pickItem_'),
      ),
    );
    await tester.tap(rows.at(2));
    await tester.tap(rows.at(0));
    await tester.tap(rows.at(3));
    await tester.pumpAndSettle();
    await shot(tester, '21_picker');
    await tester.tap(find.byKey(const Key('pickKindMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickKind_titles')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickSubMenu')));
    await tester.pumpAndSettle();
    await shot(tester, '21b_picker_titles');
    await tester.tap(find.byKey(const Key('pickSub_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickKindMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickKind_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await settle();
    await shot(tester, '22_top');
    await back();
    final colours = NColors.folderColors;
    await io(tester, () async {
      for (final (i, t) in ['Итачи Учиха', 'Наруто', 'Страна Огня'].indexed) {
        final n = v.all.firstWhere((x) => x.title == t);
        n.data['color'] = colours[(i * 3 + 1) % colours.length].toARGB32();
        if (i == 2) n.data['emblem'] = 'heart';
        await v.save(n);
      }
      final p = await v.createNode(NodeType.note, null, title: 'Розовая');
      p.data['color'] = colours.last.toARGB32();
      await v.save(p);
    });
    await settle();
    await shot(tester, '23_colours');
    final acc = await io(tester, () => v.createNode(NodeType.account, null));
    acc.data.addAll({
      'url': 'https://google.com',
      'login': 'ivan.petrov',
      'password': 'Qw7!pLm2',
    });
    acc.subAccounts = [
      SubAccount(label: 'Рабочий', login: 'i.petrov@firm.kz', password: 'x'),
    ];
    await io(tester, () => v.save(acc));
    unawaited(openNode(tester.element(find.byType(Scaffold).first), acc));
    await settle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -350));
    await settle();
    await shot(tester, '24_accounts');
    await back();
    services.web[releasesApi] = {
      'tag_name': 'v1.0.14',
      'body':
          'Обновление прямо из приложения\nНесколько аккаунтов в одной учётке',
      'assets': [
        {
          'name': 'notty-1.0.14.apk',
          'size': 24 * 1024 * 1024,
          'browser_download_url': 'https://example.com/notty-1.0.14.apk',
        },
      ],
    };
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
          ),
    );
    await settle();
    await tester.tap(find.byKey(const Key('updateCheck')));
    await settle();
    await shot(tester, '25_update');
    await back();
    await tester.tap(find.byKey(const Key('sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listView')));
    await settle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await shot(tester, '19_list');
    await back();
    await drawer('Календарь');
    await shot(tester, '20_calendar');
    await back();
    await drawer('Статистика');
    await shot(tester, '21_stats');
    await back();
    await back();

    // Light theme.
    await io(
      tester,
      () => app.updateSettings(v.settings.copyWith(theme: ThemeChoice.light)),
    );
    await settle();
    await shot(tester, '40_light_home');
    await tester.tap(find.text('Наруто'));
    await settle();
    await shot(tester, '41_light_folder');
    await tester.tap(find.text('Итачи Учиха'));
    await settle();
    await shot(tester, '42_light_note');
    await back();
    await back();
    await tester.tap(find.text('Зарплатная'));
    await settle();
    await shot(tester, '43_light_card');
    await back();
    await drawer('Статистика');
    await shot(tester, '44_light_stats');
    await back();
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
          ),
    );
    await settle();
    await tester.ensureVisible(find.byKey(const Key('theme_light')));
    await io(
      tester,
      () => app.updateSettings(v.settings.copyWith(textScale: 1.3)),
    );
    await settle();
    await shot(tester, '45_light_settings_big_text');
  });

  testWidgets('recipe', (tester) async {
    await tester.runAsync(loadFonts);
    await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final ctx = tester.element(find.byType(Scaffold).first);
    await io(tester, () => createSamples(ctx));
    await tester.pumpAndSettle();
    for (final t in ['Примеры', 'Рецепты']) {
      await tester.tap(find.text(t).first);
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }
    await shot(tester, '22_recipes');
    await tester.tap(find.text('Плов').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await shot(tester, '23_recipe');
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await shot(tester, '24_recipe_steps');
  });

  testWidgets('lifestyle', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final now = DateTime.now();
    String day(int add) {
      final d = now.add(Duration(days: add));
      return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }

    Future<Node> make(String title, String t, Map<String, Object> data) =>
        io(tester, () async {
          final n = await v.createNode(
            NodeType.note,
            null,
            title: title,
            template: t,
          );
          n.data.addAll(data);
          await v.save(n);
          return n;
        });
    await make('Дом', 'wifi', {
      'ssid': 'Home_5G',
      'password': 'kot-v-sapogah-42',
      'security': 'WPA/WPA2',
    });
    await make('Удостоверение', 'doc', {
      'kind': 'Удостоверение',
      'owner': 'Иван',
      'number': '012345678',
      'issuer': 'МВД РК',
      'issued': '2019-03-14',
      'expiry': day(40),
    });
    await make('Амоксиклав', 'med', {
      'whom': 'Я',
      'form': 'Таблетки',
      'dose': '1 таб.',
      'when': 'После еды',
      'times': ['08:00', '20:00'],
      'start': day(-2),
      'end': day(5),
      'left': '10',
      'expiry': day(300),
    });
    await make('Грудь прошлая', 'workout', {
      'date': day(-7),
      'exercises': [
        {'name': 'Жим лёжа', 'sets': 3, 'reps': 10, 'weight': 60},
      ],
    });
    await make('Грудь и трицепс', 'workout', {
      'kind': 'Силовая',
      'date': day(0),
      'duration': '70',
      'exercises': [
        {'name': 'Жим лёжа', 'sets': 4, 'reps': 8, 'weight': 65, 'done': true},
        {'name': 'Брусья', 'sets': 3, 'reps': 12, 'done': true},
        {'name': 'Французский жим', 'sets': 3, 'reps': 10, 'weight': 25},
      ],
    });
    await make('Camry 70', 'car', {
      'year': '2019',
      'plate': '123 ABC 02',
      'mileage': '120500',
      'oilAt': '112000',
      'oilEvery': '10000',
      'insurance': day(9),
      'inspection': day(200),
      'service': [
        {
          'id': 'a',
          'day': day(-60),
          'text': 'Замена масла и фильтров',
          'mileage': 112000,
          'cost': 32000,
        },
        {
          'id': 'b',
          'day': day(-20),
          'text': 'Передние колодки',
          'mileage': 118900,
          'cost': 18000,
        },
      ],
    });
    await io(tester, () => createLinkedSample(v, null));
    await tester.pumpAndSettle();

    Future<void> open(String t, String name, {double scroll = 0}) async {
      await tester.tap(find.text(t).first);
      await pumpIo(tester);
      await tester.pumpAndSettle();
      if (scroll > 0) {
        await tester.drag(find.byType(ListView).first, Offset(0, -scroll));
        await tester.pumpAndSettle();
      }
      await shot(tester, name);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await shot(tester, '30_home');
    await open('Дом', '31_wifi');
    await tester.tap(find.byKey(const Key('wifiQr')));
    await tester.pumpAndSettle();
    await shot(tester, '31_wifi_qr');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await back();
    await open('Удостоверение', '32_doc');
    await back();
    await open('Амоксиклав', '33_med', scroll: 300);
    await back();
    await open('Грудь и трицепс', '34_workout');
    await tester.tap(find.byKey(const Key('viewToggle')));
    await tester.pumpAndSettle();
    await shot(tester, '34_workout_view');
    await back();
    await open('Camry 70', '35_car');
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await shot(tester, '35_car_more');
    await back();
    await open('Наруто', '36_folder');
    await open('Сусаноо', '37_technique', scroll: 500);
    await back();
    await open('Деревня Листа', '38_location', scroll: 500);
  });

  testWidgets('kaguya universe', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final dir = await io(tester, () => buildKaguya(v));
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(openNode(ctx, dir));
    await settle();
    await shot(tester, '82_kaguya_universe');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await settle();
    await shot(tester, '83_kaguya_list');
    final kaguya = v
        .children(dir.id)
        .firstWhere((n) => n.title == 'Кагуя Синомия');
    unawaited(openNode(tester.element(find.byType(Scaffold).last), kaguya));
    await settle();
    await shot(tester, '84_kaguya_card');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle();
    await shot(tester, '84b_kaguya_about');
    await tester.tap(find.byKey(const Key('charTab_rels')));
    await settle();
    await shot(tester, '85_kaguya_relations');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await settle();
    await shot(tester, '85b_kaguya_map');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await settle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle();
    await tester.tap(find.byKey(const Key('charTab_path')));
    await settle();
    await shot(tester, '86_kaguya_path');
  });

  testWidgets('event, organisation, technique', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final (battle, guild, tech) = await io(tester, () async {
      Future<Node> make(String title, String t, Map<String, dynamic> d) async {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: title,
          template: t,
        );
        n.data.addAll(d);
        await v.save(n);
        return n;
      }

      final show = await make('Клинок пепла', 'title', {'kind': 'Аниме'});
      applyParts(show, [TitlePart(count: 12), TitlePart(count: 12)]);
      await v.save(show);
      final hero = await make('Рэн Акаги', 'character', {
        'sourceId': show.id,
        'role': 'Главный герой',
      });
      final mia = await make('Мия Сора', 'character', {'sourceId': show.id});
      final kai = await make('Кайто', 'character', {
        'sourceId': show.id,
        'role': 'Злодей',
      });
      final shade = await make('Тень', 'character', {'sourceId': show.id});
      final battle = await make('Битва у моста', 'event', {
        'kind': 'Битва',
        'sourceId': show.id,
        'ep': 17,
        'outcome': 'side1',
        'rating': 9,
      });
      for (final (n, side, role) in [
        (hero, 1, 'MVP'),
        (mia, 1, 'ранен'),
        (kai, 2, ''),
        (shade, 2, 'погиб'),
      ]) {
        final r = await v.addRelation(battle, 'participant', n);
        await v.updateRelation(battle.id, r!.id, (x) {
          x.side = side;
          x.role = role;
        });
      }
      final guild = await make('Орден рассвета', 'group', {
        'kind': 'Гильдия',
        'sourceId': show.id,
        'rating': 8,
      });
      await v.addRelation(guild, 'leader', hero);
      for (final n in [hero, mia, shade]) {
        await v.addRelation(guild, 'hasMember', n);
      }
      final tech = await make('Пламенный клинок', 'technique', {
        'kind': 'Магия',
        'sourceId': show.id,
        'rank': 'S',
        'element': 'Огонь',
        'power': 8,
        'ep': 3,
        'rating': 10,
      });
      await v.addRelation(tech, 'usedBy', hero);
      await v.addRelation(tech, 'usedBy', mia);
      return (battle, guild, tech);
    });
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    for (final (n, name) in [
      (battle, '92_event'),
      (guild, '93_group'),
      (tech, '94_technique'),
    ]) {
      unawaited(openNode(tester.element(find.byType(Scaffold).last), n));
      await settle();
      await shot(tester, name);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
      await settle();
      await shot(tester, '${name}_b');
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
    }
  });

  testWidgets('title parts and episode card', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Госпожа Кагуя: в любви как на войне',
        template: 'title',
      );
      t.data.addAll({'kind': 'Аниме', 'rating': 9, 'year': '2019'});
      applyParts(t, [
        TitlePart(count: 12, year: '2019', rating: 8),
        TitlePart(count: 12, year: '2020', rating: 9),
        TitlePart(name: 'Ultra Romantic', count: 13, year: '2022'),
        TitlePart(
          name: 'Первый поцелуй, который не кончается',
          kind: 'Фильм',
          count: 4,
          year: '2022',
          rating: 10,
        ),
        TitlePart(kind: 'Эпилог', count: 2),
      ]);
      for (final (i, r, e) in [
        (25, 9, ['😂']),
        (27, 8, ['🥰']),
        (30, 10, ['😭', '🔥']),
        (31, 7, <String>[]),
        (33, 9, ['😍']),
        (37, 10, ['😭']),
      ]) {
        t.setEpisode(i, EpisodeMark(rating: r, emotions: e));
      }
      t.setEpisode(
        34,
        EpisodeMark(
          rating: 10,
          emotions: ['😭', '😍'],
          events: 'Кагуя сама целует Миюки на крыше',
          best: 'Шары-сердечки в небе',
          quote: '«Сделай так, чтобы я в тебя влюбилась»',
        ),
      );
      advanceProgress(t, 35);
      await v.save(t);
      return t;
    });
    Future<void> settle() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await settle();
    await shot(tester, '87_title_top');
    await tester.scrollUntilVisible(
      find.byKey(const Key('titleParts')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await settle();
    await shot(tester, '88_title_seasons');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await settle();
    await shot(tester, '88b_title_seasons_more');
    await tester.ensureVisible(find.byKey(const Key('ep_34')));
    await settle();
    await tester.longPress(find.byKey(const Key('ep_34')));
    await settle();
    await shot(tester, '89_episode_card');
  });

  testWidgets('shikimori autofill', (tester) async {
    await tester.runAsync(loadFonts);
    shikiPause = Duration.zero;
    final (app, services) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    Map<String, Object> a(int id, String ru, String kind, int eps, String y) =>
        {
          'id': id,
          'name': 'Kaguya-sama',
          'russian': ru,
          'kind': kind,
          'episodes': eps,
          'aired_on': '$y-01-01',
        };
    services.web[shikiSearchUrl('Кагуя')] = [
      a(37999, 'Госпожа Кагуя: в любви как на войне', 'tv', 12, '2019'),
      a(40591, 'Госпожа Кагуя: в любви как на войне 2', 'tv', 12, '2020'),
      a(
        43608,
        'Госпожа Кагуя: Первый поцелуй, который не кончается',
        'movie',
        4,
        '2022',
      ),
      a(52198, 'Госпожа Кагуя: Ultra Romantic', 'tv', 13, '2022'),
    ];
    final t = await io(
      tester,
      () => app.vault.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      ),
    );
    final t2 = await io(tester, () async {
      final f = await app.vault.createNode(
        NodeType.folder,
        null,
        title: 'Госпожа Кагуя',
      );
      final x = await app.vault.createNode(
        NodeType.note,
        f.id,
        title: 'Госпожа Кагуя: в любви как на войне',
        template: 'title',
      );
      final k = await app.vault.createNode(
        NodeType.note,
        f.id,
        title: 'Кагуя Синомия',
        template: 'character',
      );
      k.data['sourceId'] = x.id;
      await app.vault.save(k);
      return x;
    });
    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(openNode(ctx, t));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await shot(tester, '90_shiki_search');
    await tester.tap(find.text('ОТМЕНА'));
    await tester.pumpAndSettle();
    final item = parseShikiList(services.web[shikiSearchUrl('Кагуя')]).first;
    final details = ShikiDetails(
      item: item,
      genres: ['Комедия', 'Романтика', 'Школа', 'Сэйнэн'],
      studios: ['A-1 Pictures'],
      description: 'Война признаний.',
    );
    final fr = [
      for (final i in parseShikiList(services.web[shikiSearchUrl('Кагуя')])) i,
    ];
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).last),
        MaterialPageRoute<void>(
          builder: (_) => ShikiOptionsDialog(
            title: t,
            twins: [t2],
            bundle: ShikiBundle(details, fr, [
              for (var i = 0; i < 24; i++)
                ShikiCharacter(
                  id: i + 1,
                  name: i == 0 ? 'Кагуя Синомия' : 'x$i',
                  main: i < 5,
                ),
            ]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, '91_shiki_options');
  });
}

/// A made-up map: sea, two islands, a river.
Future<File> _mapPicture(String path) async {
  const w = 360, h = 260;
  const row = (w * 3 + 3) & ~3;
  final b = ByteData(54 + row * h);
  b.setUint8(0, 0x42);
  b.setUint8(1, 0x4D);
  b.setUint32(2, 54 + row * h, Endian.little);
  b.setUint32(10, 54, Endian.little);
  b.setUint32(14, 40, Endian.little);
  b.setInt32(18, w, Endian.little);
  b.setInt32(22, -h, Endian.little);
  b.setUint16(26, 1, Endian.little);
  b.setUint16(28, 24, Endian.little);
  double land(double x, double y) {
    double blob(double cx, double cy, double rx, double ry) {
      final dx = (x - cx) / rx, dy = (y - cy) / ry;
      return 1 - (dx * dx + dy * dy);
    }

    final wobble = 0.08 * (math.sin(x * 23) + math.cos(y * 19));
    return math.max(
          blob(0.33, 0.45, 0.27, 0.40),
          math.max(blob(0.74, 0.50, 0.17, 0.33), blob(0.85, 0.22, 0.12, 0.15)),
        ) +
        wobble;
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final fx = x / w, fy = y / h;
      final l = land(fx, fy);
      int r, g, bl;
      final river =
          (fy - (0.2 + fx * 0.6 + 0.04 * math.sin(fx * 30))).abs() < 0.012 &&
          fx > 0.15 &&
          fx < 0.55;
      if (l < 0) {
        final d = (-l).clamp(0.0, 1.0);
        r = (40 - 20 * d).round();
        g = (110 - 40 * d).round();
        bl = (170 - 30 * d).round();
      } else if (river) {
        r = 60;
        g = 130;
        bl = 190;
      } else if (l < 0.06) {
        r = 214;
        g = 196;
        bl = 140;
      } else if (l > 0.55) {
        r = 130;
        g = 120;
        bl = 110;
      } else {
        r = (70 + 60 * l).round();
        g = (140 - 30 * l).round();
        bl = 70;
      }
      final o = 54 + y * row + x * 3;
      b.setUint8(o, bl);
      b.setUint8(o + 1, g);
      b.setUint8(o + 2, r);
    }
  }
  return File(path).writeAsBytes(b.buffer.asUint8List());
}
