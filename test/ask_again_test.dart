import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/dialogs/dialogs.dart' show promptText;
import 'package:notty/ui/screens/recent_screen.dart';
import 'package:notty/ui/screens/settings_screen.dart';
import 'package:notty/ui/screens/timeline_screen.dart';
import 'package:notty/ui/widgets/note_media.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t, rounds: 20);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, Widget w) async {
  unawaited(
    Navigator.push(
      t.element(find.byType(Scaffold).first),
      MaterialPageRoute<void>(builder: (_) => w),
    ),
  );
  await _settle(t);
}

void main() {
  testWidgets('a wrong new password is told in the window, which stays', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await _open(t, const SettingsScreen(section: SettingsSection.security));
    await t.scrollUntilVisible(find.byKey(const Key('decoyPassword')), 200);
    await t.tap(find.byKey(const Key('decoyPassword')));
    await _settle(t);

    Future<void> say(String s) async {
      await t.enterText(find.byType(TextField).last, s);
      await t.pump();
      await t.tap(find.byKey(const Key('promptOk')));
      await _settle(t);
    }

    await say('12');
    expect(find.text('Минимум 4 символа'), findsOneWidget);
    expect(find.text('Ложный пароль'), findsWidgets);
    expect(find.text('12'), findsOneWidget, reason: 'typed text is kept');

    await say('7788');
    await pumpUntil(t, find.text('Повторите ложный пароль'));
    expect(find.text('Повторите ложный пароль'), findsOneWidget);
    await say('7789');
    await pumpUntil(t, find.text('Пароли не совпадают'));
    expect(find.text('Пароли не совпадают'), findsOneWidget);
    expect(find.text('Повторите ложный пароль'), findsOneWidget);
    await say('7788');
    // The password is worked out, longer when the machine is busy.
    for (var i = 0; i < 40 && t.any(find.byType(AlertDialog)); i++) {
      await _settle(t);
    }
    expect(find.byType(AlertDialog), findsNothing);
    for (var i = 0; i < 40 && await t.runAsync(app.hasDecoy) != true; i++) {
      await _settle(t);
    }
    expect(await t.runAsync(app.hasDecoy), isTrue);
  });

  testWidgets('one line leaves «Недавнее» and comes back', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final a = await v.createNode(NodeType.note, null, title: 'Аня');
      final b = await v.createNode(NodeType.note, null, title: 'Боря');
      v.log.recent = [RecentItem(a.id, v.clock()), RecentItem(b.id, v.clock())];
      await v.saveLog();
    });
    await _open(t, const RecentScreen());
    await t.tap(find.byKey(const Key('recentDrop_0')));
    await t.pump(const Duration(milliseconds: 20));
    await t.pump(const Duration(milliseconds: 300));
    expect(v.log.recent, hasLength(1));
    await t.tap(find.text('ВЕРНУТЬ'));
    await _settle(t);
    expect(v.log.recent, hasLength(2));
    await t.tap(find.byKey(const Key('recentClear')));
    await t.pump(const Duration(milliseconds: 20));
    await t.pump(const Duration(milliseconds: 300));
    expect(v.log.recent, isEmpty);
    await t.tap(find.text('ВЕРНУТЬ'));
    await _settle(t);
    expect(v.log.recent, hasLength(2));
  });

  testWidgets('the timeline is searched and turned round', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      for (final (x, d) in [('Битва', '2001'), ('Экзамен', '2002')]) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: x,
          template: 'event',
        );
        n.data['date'] = d;
        n.data['order'] = int.parse(d);
        await v.save(n);
      }
    });
    await _open(t, const TimelineScreen());
    double y(String s) => t.getTopLeft(find.text(s).last).dy;
    final before = y('Битва') < y('Экзамен');
    await t.tap(find.byKey(const Key('timelineBack')));
    await _settle(t);
    expect(y('Битва') < y('Экзамен'), !before);

    await t.tap(find.byKey(const Key('timelineSearch')));
    await _settle(t);
    await t.enterText(find.byKey(const Key('timelineQuery')), 'экз');
    await _settle(t);
    expect(find.text('Экзамен'), findsWidgets);
    expect(find.text('Битва'), findsNothing);
    await t.binding.handlePopRoute();
    await _settle(t);
    expect(find.byType(TimelineScreen), findsOneWidget);
    expect(find.text('Битва'), findsWidgets);
  });

  testWidgets('files of a note are put in order at once', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      n = await v.createNode(NodeType.note, null, title: 'Фото');
      final dir = await tempDir();
      for (final (i, name) in ['10.bmp', '2.bmp', '1.bmp'].indexed) {
        final f = await writeImage(
          '${dir.path}/$i.bmp',
          0xff0000 + i * 40,
          width: 40,
          height: 40,
        );
        await v.addFileAttachment(n, f, kind: AttachmentKind.image, name: name);
      }
    });
    List<String> names() => [for (final a in n.attachments) a.name];
    final was = names();
    await _open(t, NoteMediaScreen(node: n, items: (n) => n.attachments));
    await t.tap(find.byKey(const Key('mediaOrder')));
    await _settle(t);
    await t.tap(find.byKey(const Key('mediaArrange')));
    await _settle(t);
    await t.tap(find.byKey(const Key('mediaArrange_name')));
    await pumpIo(t);
    await t.pump(const Duration(milliseconds: 20));
    await t.pump(const Duration(milliseconds: 300));
    expect(names(), ['1.bmp', '2.bmp', '10.bmp']);
    await t.tap(find.text('ВЕРНУТЬ'));
    await _settle(t);
    expect(names(), was);
  });

  testWidgets('a text typed in a window outlives the locking', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    unawaited(
      promptText(
        t.element(find.byType(Scaffold).first),
        'Описание',
        initial: 'было',
        multiline: true,
      ),
    );
    await _settle(t);
    await t.enterText(find.byType(TextField).last, 'длинный новый текст');
    await t.pump();
    unawaited(app.lock());
    await _settle(t);
    expect(app.isUnlocked, isFalse);
    expect(find.text('длинный новый текст'), findsNothing);
    await t.runAsync(() => app.unlock('master'));
    await _settle(t);
    expect(find.text('длинный новый текст'), findsOneWidget);
    await t.tap(find.byKey(const Key('unsavedNote')));
    await _settle(t);
    expect(
      app.vault.allNotes().map((n) => n.text),
      contains('длинный новый текст'),
    );
  });
}
