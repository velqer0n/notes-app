// Helper of the tests every_screen_test.dart and every_note_test.dart.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/vault.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Every screen on a small phone with big letters and a notebook where
/// everything is filled in: nothing breaks, nothing sticks out, and nowhere
/// is what lies behind a password or is left out for its age.
const _long = 'Очень длинное название, которое не влезает в одну строку';
const shutWord = 'Запертое';
const agedWord = 'Взрослое';

/// Whether the letters were found; else they are drawn as squares, wider, and
/// what sticks out tells nothing.
Future<bool> loadLetters(String family, List<String> files) async {
  // `flutter test` says where it is itself.
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter';
  final dir = '$root/bin/cache/artifacts/material_fonts';
  final l = FontLoader(family);
  for (final f in files) {
    final file = File('$dir/$f');
    if (!file.existsSync()) return false;
    l.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
  }
  await l.load();
  return true;
}

/// A note of each kind with every field filled in.
Future<List<Node>> fillNotebook(Vault v, Directory dir, Node shut) async {
  final hidden = await v.createNode(
    NodeType.note,
    shut.id,
    title: '$shutWord имя',
    template: 'title',
  );
  hidden.tags = ['$shutWord тег'];
  hidden.data.addAll({
    'genres': ['$shutWord жанр'],
    'franchise': '$shutWord группа',
    'kind': 'Аниме',
    'status': '$shutWord статус',
    'rating': 9,
  });
  hidden.starred = true;
  hidden.reminder = Reminder(at: DateTime.now().add(const Duration(days: 1)));
  final adult = await v.createNode(
    NodeType.note,
    null,
    title: '$agedWord имя',
    template: 'character',
  );
  adult.tags = ['$agedWord тег'];
  adult.data.addAll({'role': '$agedWord роль', 'sourceId': hidden.id});
  adult.starred = true;
  adult.pinned = true;
  adult.reminder = Reminder(at: DateTime.now().add(const Duration(days: 1)));
  final folder = await v.createFolder(null, _long);
  final out = <Node>[];
  final day = DateTime.now().toIso8601String().substring(0, 10);
  for (final t in templates) {
    final n = await v.createNode(
      NodeType.note,
      folder.id,
      title: '${t.name}. $_long',
      template: t.id,
    );
    for (final f in t.fields) {
      final value = switch (f.kind) {
        FieldKind.text || FieldKind.longText => _long,
        FieldKind.number => '1234567',
        FieldKind.choice => f.options.isEmpty ? _long : f.options.last,
        FieldKind.tags => [for (var i = 0; i < 9; i++) 'слово $i'],
        FieldKind.rating => 8,
        FieldKind.checklist => [
          {'text': _long, 'done': true},
          {'text': _long, 'done': false},
        ],
        FieldKind.steps => [_long, _long],
        FieldKind.link => hidden.id,
        FieldKind.date => day,
        FieldKind.times => ['08:30', '21:00'],
        FieldKind.ranking => [
          for (final x in [hidden, adult])
            RankEntry(text: x.title, targetId: x.id).toJson(),
        ],
        _ => null,
      };
      if (value != null) n.data[f.key] = value;
    }
    if (t.id == 'title') {
      n.data['kind'] = 'Аниме';
      applyParts(n, [
        TitlePart(count: 12, year: '2019'),
        TitlePart(kind: 'OVA / спешл', count: 3, year: '2020'),
      ]);
    }
    n.tags = [_long];
    await v.addRelation(n, 'friend', hidden);
    await v.addRelation(n, 'friend', adult);
    if (out.isNotEmpty) {
      await v.addRelation(n, 'friend', out.last);
    }
    await v.addFileAttachment(
      n,
      await writeImage('${dir.path}/${t.id}.bmp', 0x203040 + out.length),
      kind: AttachmentKind.image,
    );
    n.starred = out.length.isEven;
    out.add(n);
    await v.save(n);
  }
  for (final type in [NodeType.account, NodeType.person]) {
    final n = await v.createNode(type, folder.id, title: _long);
    n.tags = [_long];
    out.add(n);
    await v.save(n);
  }
  final gone = await v.createNode(
    NodeType.note,
    shut.id,
    title: '$shutWord файл',
  );
  final a = await v.addFileAttachment(
    gone,
    await writeImage('${dir.path}/$shutWord.bmp', 0x883040),
    kind: AttachmentKind.image,
  );
  await v.save(hidden);
  await v.save(adult);
  await v.trashAttachment(gone, a.id);
  final old = await v.createNode(NodeType.note, null, title: 'В корзине');
  await v.trash(old.id);
  await v.setAgeOfNotes([adult.id], Age.adult);
  // Pictures of the rest have been looked at.
  await v.setAge([
    for (final n in v.all)
      for (final a in n.attachments) a.id,
  ], Age.ordinary);
  await v.saveSettings(
    v.settings.copyWith(
      views: {
        ...v.settings.views,
        Vault.agesKey: ['ordinary'],
      },
    ),
  );
  v.relockFolders();
  return out;
}

/// Visits the screens that [which] names out of the notebook.
Future<void> visitAll(
  WidgetTester tester,
  Map<String, Widget Function()> Function(List<Node> notes) which, {
  // More things for the notebook.
  Future<void> Function(Vault v, Directory dir)? prepare,
}) async {
  var letters = false;
  await tester.runAsync(() async {
    letters = await loadLetters('Roboto', [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
    ]);
    await loadLetters('MaterialIcons', ['MaterialIcons-Regular.otf']);
  });
  final (app, _) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  final dir = (await tester.runAsync(tempDir))!;
  final shut = await io(tester, () => v.createFolder(null, 'С паролем'));
  unawaited(v.setFolderPassword(shut.id, 'xyzt'));
  for (var i = 0; i < 100 && !shut.isLocked; i++) {
    await pumpIo(tester);
  }
  final notes = await io(tester, () => fillNotebook(v, dir, shut));
  if (prepare != null) await io(tester, () => prepare(v, dir));
  await tester.pump();
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final wrong = <String>{};
  var now = '';
  final was = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!letters && d.exceptionAsString().contains('overflowed')) return;
    final at = RegExp(
      r'(lib/[\w/]+\.dart:\d+)|package:notty/([\w/]+\.dart:\d+)',
    ).firstMatch('$d');
    wrong.add(
      '$now: ${d.exceptionAsString().split('\n').first} '
      '${at?[0] ?? ''}',
    );
  };
  void look() {
    for (final e in find.byType(RichText).evaluate()) {
      final s = (e.widget as RichText).text.toPlainText();
      if (s.contains(shutWord) || s.contains(agedWord)) {
        wrong.add('$now: видно «${s.split('\n').first}»');
      }
    }
  }

  // For the eye: NOTTY_SHOTS=folder keeps a picture of each screen.
  final shots = Platform.environment['NOTTY_SHOTS'];
  var count = 0;
  Future<void> shoot(String name) async {
    if (shots == null) return;
    final ro = tester.binding.renderViews.first;
    final layer = ro.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final img = await layer.toImage(ro.paintBounds);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      final no = '${++count}'.padLeft(3, '0');
      File('$shots/$no ${name.replaceAll('/', '-')}.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> settle() async {
    await pumpIo(tester, rounds: 6);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> visit(String name, Widget Function() make) async {
    now = name;
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => make())));
    await settle();
    // Something is still being opened.
    final wait = find.byType(CircularProgressIndicator);
    for (var i = 0; i < 12 && wait.evaluate().isNotEmpty; i++) {
      await pumpIo(tester);
    }
    look();
    await shoot(name);
    final lists = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    if (lists.evaluate().isNotEmpty) {
      final p = tester.state<ScrollableState>(lists.first).position;
      for (var i = 0; i < 30 && p.hasContentDimensions; i++) {
        if (p.pixels >= p.maxScrollExtent) break;
        p.jumpTo((p.pixels + 420).clamp(0, p.maxScrollExtent));
        await tester.pump(const Duration(milliseconds: 60));
        look();
      }
    }
    // The menu behind the dots, if there is one.
    final dots = find.byIcon(Icons.more_vert).hitTestable();
    if (dots.evaluate().isNotEmpty) {
      now = '$name, меню';
      await tester.tap(dots.first);
      await settle();
      look();
    }
    nav.popUntil((r) => r.isFirst);
    await settle();
  }

  now = 'главная';
  await settle();
  look();
  for (final e in which(notes).entries) {
    await visit(e.key, e.value);
  }
  FlutterError.onError = was;
  expect(wrong, isEmpty, reason: wrong.join('\n'));
}
