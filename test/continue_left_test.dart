import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/left_off.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/data/vault.dart';

import 'package:notty/ui/screens/translator_screen.dart';

import 'fakes.dart';

Finder key(String k) => find.byKey(Key(k));

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t);
  await t.pumpAndSettle();
}

Future<(Node, Node, Node)> _left(Vault v) async {
  final video = await v.createNode(NodeType.note, null, title: 'Поездка');
  video.attachments = [
    Attachment(id: 'vid', name: 'Море.mp4', kind: AttachmentKind.video),
    Attachment(id: 'seen', name: 'Лес.mp4', kind: AttachmentKind.video),
  ];
  await v.save(video);
  v.media.resume['vid'] = const Duration(
    minutes: 12,
    seconds: 5,
  ).inMilliseconds;
  addRecent(v, video);
  addRecent(v, video, file: 'seen');
  addRecent(v, video, file: 'vid');

  final comic = await v.createNode(NodeType.note, null, title: 'Кит');
  setChapters(comic, [
    Chapter(id: 'a', att: 'x', number: '1', read: true),
    Chapter(id: 'b', att: 'y', number: '2'),
  ]);
  setMangaPlace(comic, (chapter: 'b', page: 4, into: 0));
  await v.save(comic);
  addRecent(v, comic, chapter: 'b');

  final story = await v.createNode(
    NodeType.note,
    null,
    title: 'Дорога',
    template: 'story',
  );
  story.sections = [
    Section(title: 'Начало', text: 'Раз'),
    Section(title: 'Перевал', text: 'Два'),
  ];
  setPlace(story, Place(storyParts(story)[1].id, 0));
  await v.save(story);
  addRecent(v, story);
  return (video, comic, story);
}

void main() {
  testWidgets('a comic, a story and a video left in the middle stand in one '
      'row, and go off it', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node comic, story;
    await io(t, () async => (_, comic, story) = await _left(v));
    v.notifyListeners();
    await _settle(t);
    expect(
      [for (final x in leftOff(v)) x.where],
      ['Перевал', 'Глава 2 · стр. 5', 'с 12:05'],
    );
    expect(find.text('ПРОДОЛЖИТЬ'), findsOneWidget);
    expect(find.text('Рассказ · Перевал'), findsOneWidget);
    expect(find.text('Комикс · Глава 2 · стр. 5'), findsOneWidget);

    // Off until it is opened again; back by the button.
    await t.tap(key('leftOff_${story.id}'));
    await _settle(t);
    expect(key('left_${story.id}'), findsNothing);
    await t.tap(find.text('ОТМЕНИТЬ'));
    await _settle(t);
    expect(key('left_${story.id}'), findsOneWidget);
    takeOffLeft(v, leftOff(v).first);
    expect(leftOff(v).first.key, comic.id);
    // Kept with the notebook.
    expect(DayLog.fromJson(v.log.toJson()).left.keys, [story.id]);
    addRecent(v, story);
    expect(leftOff(v).first.key, story.id);

    // Read to the end, it is not there.
    story.data['status'] = 'Прочитано';
    setChapters(comic, chaptersOf(comic)..last.read = true);
    expect([for (final x in leftOff(v)) x.key], ['vid']);
  });

  testWidgets('nothing left behind a password is shown', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node f;
    await io(t, () async {
      final (_, comic, _) = await _left(v);
      f = await v.createFolder(null, 'Тайная');
      await v.move([comic.id], f.id);
    });
    unawaited(v.setFolderPassword(f.id, 'пароль'));
    for (var i = 0; i < 60 && !v.get(f.id)!.isLocked; i++) {
      await pumpIo(t);
    }
    expect(v.get(f.id)!.isLocked, true);
    expect(
      [for (final x in leftOff(v)) x.it.note.title],
      ['Дорога', 'Поездка'],
    );
  });

  testWidgets('the translator from the home screen; its sign goes and comes '
      'back', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await _settle(t);
    await t.tap(key('homeTranslate'));
    await _settle(t);
    expect(find.byType(TranslatorScreen), findsOneWidget);
    await t.tap(find.byType(BackButton).last);
    await _settle(t);
    await t.longPress(key('homeTranslate'));
    await _settle(t);
    expect(key('homeTranslate'), findsNothing);
    expect(app.settings.views['homeTranslate'], false);
    await t.tap(find.text('ВЕРНУТЬ'));
    await _settle(t);
    expect(key('homeTranslate'), findsOneWidget);
  });
}
