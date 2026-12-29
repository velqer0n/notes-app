import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/folder_rules.dart';
import 'package:notty/data/marks.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/export_text.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/editor_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

Finder key(String k) => find.byKey(Key(k));
Finder keyed(String start) => find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith(start),
);

Future<Node> _open(WidgetTester t, Vault v, Node n) async {
  unawaited(openNode(t.element(find.byType(Scaffold).first), n));
  await pumpIo(t);
  await t.pumpAndSettle();
  return n;
}

Future<Node> _note(WidgetTester t, Vault v, String text) async =>
    (await t.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Поездка');
      n.text = text;
      await v.save(n);
      return n;
    }))!;

Future<void> _block(WidgetTester t, String kind) async {
  await t.ensureVisible(key('flowAdd'));
  await t.pumpAndSettle();
  await t.tap(key('flowAdd'));
  await t.pumpAndSettle();
  await t.ensureVisible(key('pickBlock_$kind'));
  await t.tap(key('pickBlock_$kind'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('blocks go on with the text of a plain note', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await _open(t, v, await _note(t, v, 'Начало\nПосле'));

    // At the cursor: what stood after it goes on under the block.
    await t.tap(key('contentField'));
    await t.pump();
    final field = t.widget<TextField>(key('contentField'));
    field.controller!.selection = const TextSelection.collapsed(offset: 6);
    await _block(t, 'checks');
    expect(n.text, 'Начало');
    expect(n.flow!.blocks.map((b) => b.kind), [
      BlockKind.checks,
      BlockKind.text,
    ]);
    expect(n.flow!.blocks.last.text, 'После');

    // Enter makes the next line; a tick is kept.
    await t.enterText(keyed('checkText_').first, 'паспорт\nбилет');
    await t.pumpAndSettle();
    await t.tap(keyed('check_').first);
    await t.pumpAndSettle();
    expect(n.flow!.blocks.first.text, '☑ паспорт\n☐ билет');

    // Taken away, the text is one again.
    await t.tap(keyed('blockMenu_').first);
    await t.pumpAndSettle();
    await t.tap(key('blockDelete'));
    await t.pumpAndSettle();
    await t.tap(find.text('УДАЛИТЬ'));
    await t.pumpAndSettle();
    expect(n.text, 'Начало\nПосле');
    expect(n.flow, isNull);

    // A named section of its own does not lose them, nor they it.
    await _block(t, 'table');
    await t.enterText(keyed('cell_').at(0), 'что');
    await t.enterText(keyed('cell_').at(1), 'цена');
    await t.enterText(keyed('cell_').at(2), 'чай');
    await t.pumpAndSettle();
    final table = n.flow!.blocks.first;
    expect(tableRows(table.text).first, ['что', 'цена']);
    await _block(t, 'line');
    await _block(t, 'quote');
    await t.enterText(keyed('quoteText_'), 'Дорога длинна');
    await t.enterText(keyed('quoteBy_'), 'дед');
    await pumpIo(t);
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t);
    final text = exportText(n);
    expect(text, contains('что | цена'));
    expect(text, contains('Дорога длинна\n— дед'));
    expect(v.search('длинна').single.id, n.id);

    // Undone step by step from the arrow of the note.
    await t.tap(key('noteUndo'));
    await t.pumpAndSettle();
    expect(exportText(n), isNot(contains('дед')));

    await t.tap(key('viewToggle'));
    await t.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(key('flowAdd'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a tick works in a note that is only looked at', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await _note(t, v, 'Список');
    n.flow = Section(more: {'flow': true})
      ..blocks = [Block(kind: BlockKind.checks, text: '☐ раз\n☐ два')];
    n.data['viewMode'] = true;
    await _open(t, v, n);
    await t.tap(keyed('check_').last);
    await t.pumpAndSettle();
    expect(n.flow!.blocks.single.text, '☐ раз\n☑ два');
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t);
  });

  testWidgets('a sound stands among the text, not in the list below', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await _note(t, v, 'Песня');
    n.attachments.add(
      Attachment(
        id: 'snd',
        kind: AttachmentKind.audio,
        name: 'песня.m4a',
        size: 5,
        createdAt: DateTime(2026),
      ),
    );
    await _open(t, v, n);
    await _block(t, 'media');
    await t.tap(key('blockHere_snd'));
    await t.pumpAndSettle();
    expect(n.flow!.mediaIds, {'snd'});
    expect(key('audioPlay_snd'), findsOneWidget);
    // Deleted as a file, it leaves the text too.
    await io(t, () => v.removeAttachment(n, 'snd', keepFile: true));
    await t.pumpAndSettle();
    expect(n.flow?.mediaIds ?? {}, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('styles: only a note where they were used reads them', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await _open(t, v, await _note(t, v, 'важно **старое**'));
    expect(key('styleBar'), findsNothing);
    await t.tap(key('contentField'));
    await t.pumpAndSettle();
    expect(key('styleBar'), findsOneWidget);
    expect(n.marked, isFalse);
    final c = t.widget<TextField>(key('contentField')).controller!;
    c.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await t.tap(key('styleColors'));
    await t.pumpAndSettle();
    await t.tap(key('styleHigh_1'));
    await t.pumpAndSettle();
    expect(n.text, '==🟢важно== **старое**');
    expect(n.readText, 'важно старое');
    await t.tap(key('styleHead'));
    await t.pumpAndSettle();
    expect(n.text, startsWith('# =='));
    await t.tap(key('viewToggle'));
    await t.pumpAndSettle();
    expect(find.textContaining('важно старое', findRichText: true), findsOne);
    expect(key('styleBar'), findsNothing);
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('a note made and left with an empty block is not kept', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final folder = (await t.runAsync(() async {
      final f = await v.createFolder(null, 'Дела');
      const FolderRules(plus: 'note', tags: ['дело']).writeTo(f);
      await v.save(f);
      return f;
    }))!;
    unawaited(openNode(t.element(find.byType(Scaffold).first), folder));
    await pumpIo(t);
    await t.pumpAndSettle();
    final was = v.all.length;
    // «+» makes the note at once.
    await t.tap(key('fab').last);
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byType(EditorScreen), findsOneWidget);
    await _block(t, 'checks');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(v.all.length, was);
    // Held, it is the whole menu.
    await t.longPress(key('fab').last);
    await t.pumpAndSettle();
    expect(key('create_checklist'), findsOneWidget);
  });

  testWidgets('what the folder gives is set in the folder', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final f = (await t.runAsync(() => v.createFolder(null, 'Рецепты')))!;
    await t.pumpAndSettle();
    unawaited(editFolder(t.element(find.byType(Scaffold).first), f));
    await t.pumpAndSettle();
    await t.ensureVisible(key('folderRules'));
    await t.tap(key('folderRules'));
    await t.pumpAndSettle();
    await t.tap(key('rule_plus'));
    await t.pumpAndSettle();
    await t.ensureVisible(key('plus_recipe'));
    await t.tap(key('plus_recipe'));
    await t.pumpAndSettle();
    await t.tap(key('rule_tags'));
    await t.pumpAndSettle();
    await t.enterText(key('tagSearch'), 'еда');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.text('ГОТОВО').last);
    await t.pumpAndSettle();
    await t.tap(key('rulesDone'));
    await t.pumpAndSettle();
    expect(find.textContaining('#еда'), findsOneWidget);
    await t.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(t);
    await t.pumpAndSettle();
    final r = FolderRules.of(f);
    expect((r.plus, r.tags.single), ('recipe', 'еда'));
  });

  testWidgets('find and replace in a note, and back', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await _note(t, v, 'Кен и Кен. [[Кен]]');
    n.sections = [Section(title: 'Ещё', text: 'Кен')];
    await _open(t, v, n);
    await t.tap(key('editorMenu'));
    await t.pumpAndSettle();
    await t.tap(key('menuMore'));
    await t.pumpAndSettle();
    await t.ensureVisible(key('menu_replace'));
    await t.tap(key('menu_replace'));
    await t.pumpAndSettle();
    await t.enterText(key('replaceWhat'), 'Кен');
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(key('replaceTo'), 'Том');
    await t.pump(const Duration(milliseconds: 300));
    // The link is left as it is until ticked; one more place is left out.
    await t.tap(key('hit_1'));
    await t.pumpAndSettle();
    expect(find.textContaining('2 из 4'), findsOneWidget);
    await t.tap(key('replaceDo'));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(n.text, 'Том и Кен. [[Кен]]');
    expect(find.text('Том'), findsOneWidget); // the section shows it
    await t.tap(find.text('ОТМЕНИТЬ'));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(n.text, 'Кен и Кен. [[Кен]]');
    expect(n.sections.single.text, 'Кен');
    expect(find.text('Кен'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t);
  });

  testWidgets('searches that led somewhere are kept and pinned', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await _note(t, v, 'про море');
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.search));
    await t.pumpAndSettle();
    await t.enterText(key('searchField'), 'нет такого');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    await t.enterText(key('searchField'), 'море');
    await t.pumpAndSettle();
    await t.tap(find.text('Поездка'));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(key('searchField'), '');
    await t.pumpAndSettle();
    expect(key('past_море'), findsOneWidget);
    expect(key('past_нет такого'), findsNothing);
    await t.tap(key('pastPin_море'));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(v.log.searchPins, ['море']);
    expect(v.log.searches, isEmpty);
    await t.tap(key('past_море'));
    await t.pumpAndSettle();
    expect(find.text('Поездка'), findsOneWidget);
  });

  testWidgets('by folders in order, and a search kept whole', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node a, b;
    await io(t, () async {
      a = await v.createFolder(null, 'Автор А');
      b = await v.createFolder(null, 'Другое');
      for (final (name, to) in [('Раз', a), ('Два', b), ('Три', null)]) {
        final n = await v.createNode(NodeType.note, to?.id, title: name)
          ..text = 'про море';
        if (name != 'Три') {
          n.data['chapters'] = [
            {'id': name, 'n': '1', 'p': 3, if (name == 'Два') 'read': true},
          ];
        }
        await v.save(n);
      }
    });
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.search));
    await t.pumpAndSettle();
    await t.enterText(key('searchField'), 'море');
    await t.pumpAndSettle();
    await t.tap(key('searchPlaces'));
    await t.pumpAndSettle();
    for (final f in [b, a]) {
      await t.tap(key('placeAdd'));
      await t.pumpAndSettle();
      await t.tap(key('pick_${f.id}'));
      await t.pumpAndSettle();
      await t.tap(find.text('ЗДЕСЬ'));
      await t.pumpAndSettle();
    }
    await t.tap(key('placeOk'));
    await t.pumpAndSettle();
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(y('Другое · 1') < y('Автор А · 1'), true);
    expect(y('Автор А · 1') < y('Всё остальное · 1'), true);
    expect(y('Автор А · 1') < y('Раз') && y('Раз') < y('Три'), true);

    await t.enterText(key('searchField'), 'непрочитанные комиксы');
    await t.pumpAndSettle();
    expect(find.text('Раз'), findsOneWidget);
    expect(find.text('Два'), findsNothing);
    expect(find.text('Три'), findsNothing);
    await t.tap(key('searchSave'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Новое');
    await t.pump();
    await t.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.enterText(key('searchField'), '');
    await t.pumpAndSettle();
    await t.tap(find.text('Во всех папках'));
    await t.pumpAndSettle();
    expect(v.log.places['text']!.everywhere, true);
    await t.tap(key('saved_Новое'));
    await t.pumpAndSettle();
    expect(find.text('Раз'), findsOneWidget);
    expect(find.text('Автор А · 1'), findsOneWidget);
    // Kept with the vault.
    final log = DayLog.fromJson(v.log.toJson());
    expect(log.saved.single.places.folders, [b.id, a.id]);
    expect(log.saved.single.query, 'непрочитанные комиксы');
    await t.pump(const Duration(seconds: 5));
    await pumpIo(t);
  });

  testWidgets('over the keyboard: what is added, and it is added', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final n = await _open(t, app.vault, await _note(t, app.vault, 'текст'));
    expect(key('keys_image'), findsNothing);
    await t.tap(key('contentField'));
    t.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(t.view.reset);
    await t.pumpAndSettle();
    for (final k in ['image', 'camera', 'audio', 'file', 'more']) {
      expect(key('keys_$k').hitTestable(), findsOneWidget);
    }
    expect(key('styleBold').hitTestable(), findsOneWidget);
    // The keyboard goes while the photos are chosen: they come all the same.
    final f = await io(
      t,
      () async => writeImage('${(await tempDir()).path}/a.bmp', 0x336699),
    );
    s.images.add(f);
    s.onPick = () => t.view.viewInsets = FakeViewPadding.zero;
    await t.tap(key('keys_image'));
    for (var i = 0; i < 20 && n.attachments.isEmpty; i++) {
      await pumpIo(t, rounds: 5);
    }
    expect(n.attachments, hasLength(1));
    await pumpIo(t, rounds: 10);
    expect(key('keys_image'), findsNothing);
    // On its side: one row, all in it.
    t.view.physicalSize = const Size(2340, 1080);
    t.view.devicePixelRatio = 3;
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await pumpIo(t, rounds: 10);
    expect(key('keysFiles'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
