// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
// Renders real screenshots with real fonts (not part of the normal test run):
//   flutter test test_screens/screens_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/screens/settings_screen.dart'
    show createLinkedSample, createSamples;

import '../test/fakes.dart';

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
      'phone': '+7 700 000 0000',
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

  testWidgets('linked universe', (tester) async {
    await tester.runAsync(loadFonts);
    final (app, _) = await startApp(tester);
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2340);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () => createLinkedSample(v, null));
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
    await tester.tap(find.text('Итачи Учиха'));
    await settle();
    await shot(tester, '12_itachi');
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
}
