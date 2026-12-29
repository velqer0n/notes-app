import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/name_book.dart';
import 'package:notty/data/translate_text.dart';
import 'package:notty/ui/names_sheet.dart';

import 'fakes.dart';

void main() {
  test('the smart one is told only the names that are there', () {
    final p = smartPrompt(
      ['Kano, run!'],
      'en',
      'ru',
      names: [('kano', 'Кано'), ('Tori', 'Тори')],
    );
    expect(p, contains('Say names so: kano = Кано.'));
    expect(p, isNot(contains('Tori')));
    expect(p, endsWith('\n\n1. Kano, run!'));
  });

  testWidgets('names of a folder and of an author hold for all of theirs', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node dir, a, b, c;
    await io(t, () async {
      dir = await v.createNode(NodeType.folder, null, title: 'Серия');
      a = await v.createNode(NodeType.note, dir.id, title: 'Кит');
      b = await v.createNode(NodeType.note, dir.id, title: 'Кит 2');
      c = await v.createNode(NodeType.note, null, title: 'Другое');
      a.data['author'] = ['Лис'];
      c.data['artists'] = 'лис';
      await v.save(a);
      await v.save(c);
    });
    unawaited(showNames(t.element(find.byType(Scaffold).first), a));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Только здесь'), findsOneWidget);
    Future<void> add(String was, String now, String? place) async {
      if (place != null) await t.tap(find.text(place));
      await t.enterText(find.byKey(const Key('nameWas')), was);
      await t.enterText(find.byKey(const Key('nameNow')), now);
      await t.tap(find.byKey(const Key('nameAdd')));
      await pumpIo(t);
      await t.pumpAndSettle();
    }

    await add('Кана', 'Кано', 'Вся папка «Серия»');
    await add('Тори', 'Тория', 'Всё у автора Лис');
    await add('кана', 'Канон', 'Только здесь');
    expect(find.text('Тори → Тория'), findsOneWidget);
    // The nearest wins, and one name is not said twice.
    expect(fixesFor(v, a), [('кана', 'Канон'), ('Тори', 'Тория')]);
    expect(fixesFor(v, b), [('Кана', 'Кано')]);
    expect(fixesFor(v, c), [('Тори', 'Тория')]);

    final kept = DayLog.fromJson(v.log.toJson());
    expect(kept.names.keys, ['лис']);

    await t.tap(find.byKey(const Key('nameDrop_Тори')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(fixesFor(v, c), isEmpty);
    expect(v.log.names, isEmpty);
    // Of a note behind a password the author is not offered.
    unawaited(v.setFolderPassword(dir.id, 'пароль'));
    for (var i = 0; i < 80 && !dir.isLocked; i++) {
      await pumpIo(t);
    }
    expect(dir.isLocked, true);
    expect(namePlaces(v, a).whereType<AuthorNames>(), isEmpty);
  });
}
