import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/app_drawer.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title, {
  String? template,
  String? parent,
  NodeType type = NodeType.note,
}) async => (await tester.runAsync(
  () => v.createNode(type, parent, title: title, template: template),
))!;

Future<void> _open(WidgetTester tester, Node n) async {
  unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Finder f) => tester.scrollUntilVisible(
  f,
  200,
  scrollable: find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .first,
);

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('organisation: many members at once, role, leader, removal', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final konoha = await _make(tester, v, 'Коноха', type: NodeType.folder);
    final anbu = await _make(
      tester,
      v,
      'АНБУ',
      template: 'group',
      parent: konoha.id,
    );
    final itachi = await _make(
      tester,
      v,
      'Итачи',
      template: 'character',
      parent: konoha.id,
    );
    final kakashi = await _make(
      tester,
      v,
      'Какаши',
      template: 'character',
      parent: konoha.id,
    );
    await _make(tester, v, 'Рамен', template: 'recipe', parent: konoha.id);
    await tester.pumpAndSettle();
    await _open(tester, anbu);

    await _show(tester, find.byKey(const Key('addMember')));
    await tester.tap(find.byKey(const Key('addMember')));
    await tester.pumpAndSettle();
    // Only characters are offered.
    expect(find.byKey(Key('pickItem_${itachi.id}')), findsOneWidget);
    expect(find.text('Рамен'), findsNothing);
    await tester.tap(find.byKey(const Key('pickAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.membersOf(anbu).map((n) => n.id).toSet(), {itachi.id, kakashi.id});
    expect(find.text('В «АНБУ» добавлено: 2'), findsOneWidget);

    // Long press: role, leader, removal.
    await tester.ensureVisible(find.byKey(Key('member_${kakashi.id}')));
    await tester.longPress(find.byKey(Key('member_${kakashi.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memberLeader')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(
      v.relationsOf(anbu).where((r) => r.kind.id == 'leader').single.other.id,
      kakashi.id,
    );
    await tester.ensureVisible(find.byKey(Key('member_${itachi.id}')));
    await tester.longPress(find.byKey(Key('member_${itachi.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memberRemove')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.membersOf(anbu).map((n) => n.id), [kakashi.id]);
  });

  testWidgets('selected characters go into an organisation together', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final konoha = await _make(tester, v, 'Коноха', type: NodeType.folder);
    final root = await _make(
      tester,
      v,
      'Корень',
      template: 'group',
      parent: konoha.id,
    );
    final sai = await _make(
      tester,
      v,
      'Сай',
      template: 'character',
      parent: konoha.id,
    );
    final danzo = await _make(
      tester,
      v,
      'Данзо',
      template: 'character',
      parent: konoha.id,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Коноха'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сай'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Данзо'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('toGroup')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Корень')),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.membersOf(root).map((n) => n.id).toSet(), {sai.id, danzo.id});
  });

  testWidgets('search inside a folder, or in every folder', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final naruto = await _make(tester, v, 'Наруто', type: NodeType.folder);
    await _make(tester, v, 'Хината', template: 'character', parent: naruto.id);
    await _make(tester, v, 'Хината (косплей)');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Наруто'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('searchField')), 'хината');
    await tester.pumpAndSettle();
    expect(find.text('Хината'), findsOneWidget);
    expect(find.text('Хината (косплей)'), findsNothing);
    await tester.tap(find.byKey(const Key('searchEverywhere')));
    await tester.pumpAndSettle();
    expect(find.text('Хината'), findsOneWidget);
    expect(find.text('Хината (косплей)'), findsOneWidget);
  });

  testWidgets('section photos: several at once, original kept on request', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    for (var i = 0; i < 3; i++) {
      services.images.add(
        (await tester.runAsync(
          () => writeImage('${services.root.path}/p$i.bmp', 0x336699 + i),
        ))!,
      );
    }
    final hero = await _make(tester, v, 'Мэй', template: 'character');
    hero.sections = [Section(title: 'История')];
    await tester.runAsync(() => v.save(hero));
    await tester.pumpAndSettle();
    await _open(tester, hero);
    // An empty section waits as a chip: open it first.
    final chip = find.byKey(const Key('openSection_История'));
    await _show(tester, chip);
    unawaited(Scrollable.ensureVisible(tester.element(chip), alignment: 0.4));
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();

    final add = find.byTooltip('Фото в раздел');
    await _show(tester, add);
    unawaited(Scrollable.ensureVisible(tester.element(add), alignment: 0.4));
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    // Originals by default now; the switch flips to WebP and back.
    expect(find.text('Оригинал'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickCompress')));
    await tester.pumpAndSettle();
    expect(find.text('Сжать (WebP)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickCompress')));
    await tester.pumpAndSettle();
    expect(find.text('Оригинал'), findsOneWidget);
    services.pickMany = 2;
    await tester.tap(find.text('Из галереи (можно несколько)'));
    // Writing two photos can take a while on a slow machine: wait for them,
    // not for a fixed moment.
    for (var i = 0; i < 50; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 100));
      if ((v.get(hero.id)?.sections.firstOrNull?.images.length ?? 0) >= 2) {
        break;
      }
    }
    // Not «settle»: the pictures may still be read, with a wheel turning.
    await pumpIo(tester);
    expect(services.pickCompress.last, isFalse);
    expect(v.get(hero.id)!.sections.first.images, hasLength(2));
    // Remembered for the next ones.
    expect(v.settings.compressImages, isFalse);
  });

  testWidgets('screens opened from the menu open it with a swipe', (
    tester,
  ) async {
    await startApp(tester);
    await setupVault(tester);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('drawer_favorites')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(AppDrawer), findsNothing);
    await tester.dragFrom(const Offset(20, 600), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(find.byType(AppDrawer), findsOneWidget);
    await _back(tester);
    expect(find.byType(AppDrawer), findsNothing);
  });
}
