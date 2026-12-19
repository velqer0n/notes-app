import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/widgets/note_multi_picker.dart';

import 'fakes.dart';

Future<void> createFolder(
  WidgetTester tester,
  String name, {
  String? password,
}) async {
  await tester.tap(find.byKey(const Key('fab')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('create_folder')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('folderName')), name);
  if (password != null) {
    await tester.enterText(find.byKey(const Key('folderPw')), password);
    await tester.enterText(find.byKey(const Key('folderPw2')), password);
  }
  await tester.tap(find.text('СОХРАНИТЬ'));
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

/// Android system back button.
Future<void> goBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('first launch: create master password, then home is empty', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    expect(find.text('Придумайте мастер-пароль'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('masterPw')), 'abcd');
    await tester.enterText(find.byKey(const Key('masterPw2')), 'abce');
    await tester.tap(find.byKey(const Key('unlockBtn')));
    await tester.pump();
    expect(find.text('Пароли не совпадают'), findsOneWidget);

    await setupVault(tester);
    expect(app.status, LockStatus.unlocked);
    expect(find.textContaining('Пусто'), findsOneWidget);
  });

  testWidgets('folders, notes, persistence across lock/unlock', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);

    await createFolder(tester, 'Games');
    expect(find.text('Games'), findsOneWidget);

    await tester.tap(find.text('Games'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('path_root')), findsOneWidget);

    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_note')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('titleField')),
      'Characters girls',
    );
    await tester.enterText(
      find.byKey(const Key('contentField')),
      'Bioshock infinite\nЭлизабет',
    );
    await goBack(tester);
    expect(find.text('Characters girls'), findsOneWidget);

    // lock and unlock with the wrong, then the right password
    unawaited(app.lock());
    await pumpUntil(tester, find.byKey(const Key('masterPw')));
    await tester.enterText(find.byKey(const Key('masterPw')), 'wrong');
    await tester.tap(find.byKey(const Key('unlockBtn')));
    await pumpUntil(tester, find.text('Неверный пароль'));
    await tester.enterText(find.byKey(const Key('masterPw')), 'master');
    await tester.tap(find.byKey(const Key('unlockBtn')));
    await pumpUntil(tester, find.text('Games'));
    await tester.pumpAndSettle();

    // The app opens where it was left: inside Games.
    expect(find.text('Games'), findsWidgets);
    expect(find.text('Characters girls'), findsOneWidget);
    final note = app.vault.allNotes().single;
    expect(note.title, 'Characters girls');
    expect(note.text, contains('Элизабет'));
    expect(app.vault.path(note.id).first.title, 'Games');
  });

  testWidgets('an untouched new note is not kept', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_Игра')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await goBack(tester);
    expect(app.vault.count, 0);
  });

  testWidgets('locked folder asks for its password', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await createFolder(tester, 'Money', password: '1234');
    expect(find.byIcon(Icons.lock), findsOneWidget);
    app.vault.relockFolders();
    await tester.pump();

    await tester.tap(find.text('Money'));
    await tester.pumpAndSettle();
    expect(find.textContaining('под паролем'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '0000');
    await tester.pump();
    await tester.tap(find.text('ОТКРЫТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Неверный пароль'), findsOneWidget);
    expect(find.byKey(const Key('path_root')), findsNothing);

    await tester.tap(find.text('Money'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '1234');
    await tester.pump();
    await tester.tap(find.text('ОТКРЫТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('path_root')), findsOneWidget);
  });

  testWidgets('account: password hidden, copy clears clipboard, generator', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_account')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('titleField')), 'Mail.ru');
    await tester.enterText(find.byKey(const Key('acc_login')), 'zh.user');
    await tester.enterText(
      find.byKey(const Key('acc_password')),
      'Secret#2026',
    );

    final field = tester.widget<TextField>(
      find.byKey(const Key('acc_password')),
    );
    expect(field.obscureText, isTrue);

    await tester.tap(find.byKey(const Key('copy_password')));
    await tester.pump();
    expect(services.copied.last.$1, 'Secret#2026');
    expect(services.copied.last.$2, const Duration(seconds: 60));

    await tester.tap(find.byKey(const Key('generate')));
    await tester.pumpAndSettle();
    final generated = tester
        .widget<SelectableText>(find.byKey(const Key('generated')))
        .data!;
    await tester.tap(find.byKey(const Key('useGenerated')));
    await tester.pumpAndSettle();
    await goBack(tester);

    final acc = app.vault.byType(NodeType.account).single;
    expect(acc.str('password'), generated);
    expect(acc.data['passwordHistory'], ['Secret#2026']);
    expect(app.vault.search('zh.user'), hasLength(1));
    expect(app.vault.search(generated), isEmpty);
  });

  testWidgets('templates: title with genres, filter and rating sort', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> title(String name, String genre, int rating) async {
      final n = (await tester.runAsync(
        () => v.createNode(NodeType.note, null, title: name, template: 'title'),
      ))!;
      n.data.addAll({
        'kind': 'Аниме',
        'genres': [genre],
        'rating': rating,
      });
      await tester.runAsync(() => v.save(n));
      return n;
    }

    await title('Наруто', 'Сёнэн', 7);
    await title('Клинок', 'Сёнэн', 9);
    await title('Тетрадь смерти', 'Психология', 10);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('facet_Сёнэн')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filterDone')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activeFilter')), findsOneWidget);
    expect(find.text('Тетрадь смерти'), findsNothing);
    expect(find.text('Наруто'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sort_rating')));
    await pumpIo(tester);
    await tester.tapAt(const Offset(10, 10)); // close the sheet
    await tester.pumpAndSettle();
    final klinok = tester.getTopLeft(find.text('Клинок'));
    final naruto = tester.getTopLeft(find.text('Наруто'));
    expect(klinok.dx < naruto.dx || klinok.dy < naruto.dy, isTrue);
    expect(v.sortFor(null).mode, SortMode.rating);
  });

  testWidgets('top: places can be added and linked to notes', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final game = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Divinity Original Sin 2',
        template: 'title',
      ),
    ))!;
    final hero = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Итачи',
        template: 'character',
      ),
    ))!;

    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    // "Топ" is under "Ещё" by default.
    expect(find.byKey(const Key('create_top')), findsNothing);
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_top')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('titleField')), 'Топ игр');
    await tester.tap(find.byKey(const Key('addPlace')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Warcraft III');
    await tester.ensureVisible(find.byKey(const Key('addPlaceFromNote')));
    await tester.tap(find.byKey(const Key('addPlaceFromNote')));
    await tester.pumpAndSettle();
    // Anime and characters in one top, picked together.
    await tester.tap(find.text('Divinity Original Sin 2').last);
    await tester.tap(find.text('Итачи').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await tester.pumpAndSettle();
    await goBack(tester);

    final top = v.all.firstWhere((n) => n.title == 'Топ игр');
    final entries = rankEntries(top, 'ranking');
    expect(entries.map((e) => e.text), [
      'Warcraft III',
      'Divinity Original Sin 2',
      'Итачи',
    ]);
    expect(entries[1].targetId, game.id);
    expect(entries.last.targetId, hero.id);
    expect(v.search('warcraft').single.id, top.id);
  });

  testWidgets('title hub: add a linked character, then a power top', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(
      tester,
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Реинкарнация безработного',
        template: 'title',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Реинкарнация безработного'));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('hubAddCharacter')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // Clear of the bottom bar.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubAddCharacter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubNewCharacter')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('titleField')), 'Сильфиетта');
    await goBack(tester);

    await tester.scrollUntilVisible(
      find.byKey(const Key('hubTop')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Персонажи (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('hubTop')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(
      find.text('Топ по силе — Реинкарнация безработного'),
      findsOneWidget,
    );
    expect(find.text('Сильфиетта'), findsWidgets);
    await goBack(tester);

    final novel = v.all.firstWhere(
      (n) => n.title == 'Реинкарнация безработного',
    );
    final sylphy = v.all.firstWhere((n) => n.title == 'Сильфиетта');
    expect(sylphy.data['sourceId'], novel.id);
    expect(sylphy.sections.map((x) => x.title), contains('Характер'));
    final top = v.all.firstWhere((n) => n.template?.id == 'top');
    expect(rankEntries(top, 'ranking').single.targetId, sylphy.id);
    expect(v.backlinks(novel.id).map((n) => n.id), contains(top.id));
  });

  testWidgets('delete goes to trash and can be undone', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await createFolder(tester, 'Old');
    await tester.longPress(find.text('Old'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('action_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('УДАЛИТЬ'));
    await pumpIo(tester);
    expect(find.text('Old'), findsNothing);
    expect(app.vault.trashed(), hasLength(1));
    await tester.tap(find.text('ОТМЕНА'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Old'), findsOneWidget);
  });

  testWidgets('search finds text inside notes', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = (await tester.runAsync(
      () => app.vault.createNode(NodeType.person, null, title: 'Асхат'),
    ))!;
    n.entries = [
      TimelineEntry(
        date: DateTime(2026, 3, 12),
        text: 'Одолжил 5000 до зарплаты',
      ),
    ];
    await tester.runAsync(() => app.vault.save(n));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Поиск'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('searchField')), 'зарплаты');
    await tester.pumpAndSettle();
    expect(find.text('Асхат'), findsOneWidget);
  });

  testWidgets('auto-lock after the timeout, but not while a picker is open', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    expect(app.vault.settings.autoLockSeconds, 60);
    app.maybeAutoLock(const Duration(seconds: 30));
    expect(app.isUnlocked, isTrue);
    services.busy = 1;
    app.maybeAutoLock(const Duration(minutes: 5));
    expect(app.isUnlocked, isTrue);
    services.busy = 0;
    app.maybeAutoLock(const Duration(minutes: 5));
    await pumpIo(tester);
    expect(app.status, LockStatus.locked);
  });

  testWidgets('fingerprint: lock screen unlocks by itself after a scan', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    services.bioAvailable = true;
    await setupVault(tester);
    expect(await io(tester, () => app.setBiometrics(true)), isTrue);
    expect(services.bioKey, isNotNull);

    // A failed scan leaves the password screen.
    services.bioSucceeds = false;
    unawaited(app.lock());
    await pumpUntil(tester, find.byIcon(Icons.fingerprint));
    expect(app.status, LockStatus.locked);

    // Tapping the fingerprint with a good scan opens the vault.
    services.bioSucceeds = true;
    await tester.tap(find.byIcon(Icons.fingerprint));
    await pumpIo(tester);
    expect(app.status, LockStatus.unlocked);

    // Turning it off removes the stored key.
    await io(tester, () => app.setBiometrics(false));
    expect(services.bioKey, isNull);
  });

  test('sort is stable regardless of insertion order', () {
    final nodes = [
      for (final t in ['b', 'A', 'a', '10', '9'])
        Node(id: t, type: NodeType.note, title: t),
    ];
    Vault.sortNodes(nodes, SortSpec.defaultSpec);
    expect(nodes.map((n) => n.title), ['9', '10', 'A', 'a', 'b']);
  });

  testWidgets('multi picker: titles by kind, characters by group', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> make(String t, String tpl, Map<String, dynamic> d) async {
      final n = (await tester.runAsync(
        () => v.createNode(NodeType.note, null, title: t, template: tpl),
      ))!;
      n.data.addAll(d);
      await tester.runAsync(() => v.save(n));
      return n;
    }

    Finder item(Node n) => find.byKey(Key('pickItem_${n.id}'));
    final naruto = await make('Наруто', 'title', {
      'kind': 'Аниме',
      'franchise': 'Наруто',
    });
    final boruto = await make('Боруто', 'title', {
      'kind': 'Аниме',
      'franchise': 'Наруто',
    });
    final berserk = await make('Берсерк', 'title', {'kind': 'Манга'});
    final mt = await make('Реинкарнация безработного', 'title', {
      'kind': 'Ранобэ',
    });
    final itachi = await make('Итачи', 'character', {'sourceId': naruto.id});
    final rudeus = await make('Рудеус', 'character', {'sourceId': mt.id});

    final ctx = tester.element(find.byType(Scaffold).first);
    final res = pickNotes(ctx, v, exclude: '', kind: PickKind.titles);
    await tester.pumpAndSettle();
    Future<void> menu(String opener, String item) async {
      await tester.tap(find.byKey(Key(opener)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(item)));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const Key('pickSubMenu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pickSub_Аниме')), findsOneWidget);
    expect(find.text('Аниме  2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickSub_Манга')));
    await tester.pumpAndSettle();
    expect(item(berserk), findsOneWidget);
    expect(item(boruto), findsNothing);

    // "Выбрать все" takes everything shown, and only that.
    await menu('pickSubMenu', 'pickSub_all');
    await tester.tap(find.byKey(const Key('pickAll')));
    await tester.pump();
    expect(find.text('ДОБАВИТЬ (4)'), findsOneWidget);
    expect(find.text('Снять выбор'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickAll')));
    await tester.pump();
    expect(find.text('ДОБАВИТЬ'), findsOneWidget);

    await menu('pickKindMenu', 'pickKind_characters');
    await tester.tap(find.byKey(const Key('pickSubMenu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pickSub_Наруто')), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('pickSub_Реинкарнация безработного')),
    );
    await tester.pumpAndSettle();
    expect(item(itachi), findsNothing);
    await tester.tap(item(rudeus));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pickManyOk')), findsNothing);
    expect((await res)!.single.title, 'Рудеус');
    expect(subKindFor('Аниме'), 'Аниме');
  });
}
