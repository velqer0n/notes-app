// Goes through the app and presses everything. NOT part of the suite:
// scripts/crawl.sh copies it into test/, runs it, and removes it again.
// Every kind of note (empty and filled), every line of the menu, every
// section of the settings; on each every button is pressed once, and in the
// menus and sheets that open, every button there. Errors go to $NOTTY_CRAWL.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/drawer_items.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/settings_screen.dart';

import 'fakes.dart';

final env = Platform.environment;
final out = File(env['NOTTY_CRAWL'] ?? '/tmp/notty-crawl.txt');
final shard = int.parse(env['CRAWL_SHARD'] ?? '0');
final shards = int.parse(env['CRAWL_SHARDS'] ?? '1');
final only = env['CRAWL_ONLY'] ?? '';
final big = env['CRAWL_BIG'] == '1';

/// Set: only a picture of every screen goes there, nothing is pressed.
final shots = env['CRAWL_SHOTS'] ?? '';
const fonts = '/opt/sdk/flutter/bin/cache/artifacts/material_fonts';

void say(String s) =>
    out.writeAsStringSync('$s\n', mode: FileMode.append, flush: true);

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(
      Future.value(ByteData.view(File('$fonts/$f').readAsBytesSync().buffer)),
    );
  }
  await l.load();
}

Future<void> _shot(WidgetTester tester, String path) async {
  final ro = tester.binding.renderViews.first;
  await tester.runAsync(() async {
    final img = await (ro.debugLayer! as OffsetLayer).toImage(ro.paintBounds);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

String _label(Element e) {
  final w = e.widget;
  final key = w.key == null ? '' : '${w.key}';
  final texts = <String>[];
  void walk(Element x) {
    if (texts.length > 2) return;
    final v = x.widget;
    if (v is Text && (v.data ?? '').isNotEmpty) texts.add(v.data!);
    if (v is Icon && v.icon != null) {
      texts.add('icon ${v.icon!.codePoint.toRadixString(16)}');
    }
    x.visitChildren(walk);
  }

  walk(e);
  // The nearest keyed parent tells more than an index.
  var up = '';
  if (key.isEmpty) {
    var n = 0;
    e.visitAncestorElements((a) {
      final k = a.widget.key;
      if (k is ValueKey<String>) {
        up = '^${k.value}';
        return false;
      }
      return ++n < 25;
    });
  }
  return '$key$up "${texts.join(' | ')}"';
}

/// Everything on the top route that can be pressed.
List<Element> pressables(WidgetTester t) {
  final found = <Element>[];
  final f = find.byWidgetPredicate(
    (w) =>
        w is InkResponse && (w.onTap != null) ||
        w is GestureDetector && w.onTap != null && w.child != null,
  );
  for (final e in f.hitTestable().evaluate()) {
    found.add(e);
  }
  return found;
}

void main() {
  testWidgets('crawl', (tester) async {
    tester.view.physicalSize = Size(big ? 360 : 412, 1500);
    await tester.runAsync(() async {
      await _font('Roboto', [
        'Roboto-Regular.ttf',
        'Roboto-Medium.ttf',
        'Roboto-Bold.ttf',
      ]);
      await _font('MaterialIcons', ['MaterialIcons-Regular.otf']);
    });
    final (app, services) = await startApp(tester);
    tester.view.physicalSize = Size(big ? 360 : 412, 1500);
    tester.view.devicePixelRatio = 1;
    if (big) tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await setupVault(tester);
    final v = app.vault;
    services.pickedFiles = [];

    var where = '';
    final seen = <String>{};
    void problem(Object e, StackTrace? st, [String extra = '']) {
      final mine = '$st'
          .split('\n')
          .where((l) => l.contains('package:notty/'))
          .take(4)
          .join('\n      ');
      final first = '$e'.split('\n').take(3).join(' ');
      final id = '$first|$mine|$extra';
      if (!seen.add(id)) return;
      say('!! $where\n   $first\n   $extra\n      $mine');
    }

    final wasOn = FlutterError.onError;
    FlutterError.onError = (d) {
      final info = d
          .toString()
          .split('\n')
          .where(
            (l) =>
                l.contains('/lib/') ||
                l.contains('overflowed') ||
                l.contains('creator:'),
          )
          .take(4)
          .join(' ');
      problem(d.exception, d.stack, info);
    };

    Future<void> settle([int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump(const Duration(milliseconds: 90));
      }
    }

    final image = await tester.runAsync(
      () => writeImage('${services.root.path}/p.bmp', 0x4477AA),
    );

    final others = <String, Node>{};
    Future<Node> make(
      NoteTemplate? t,
      bool full,
      NodeType type,
    ) => io(tester, () async {
      final n = await v.createNode(
        type,
        null,
        title: full
            ? 'Очень длинное название заметки для проверки ${t?.name ?? type.name}'
            : '',
        template: t?.id,
      );
      if (!full) return n;
      n.data['rating'] = 8;
      n.tags = ['метка один', 'длинная метка номер два'];
      for (final f in t?.fields ?? const <TemplateField>[]) {
        final o = f.options;
        switch (f.kind) {
          case FieldKind.text:
            n.data[f.key] = 'Значение поля ${f.label}';
          case FieldKind.number:
            n.data[f.key] = '12';
          case FieldKind.choice:
            n.data[f.key] = o.isEmpty ? 'Своё значение' : o.first;
          case FieldKind.tags:
            n.data[f.key] = [...o.take(4), 'Своё'];
          case FieldKind.date:
            n.data[f.key] = '2026-12-30';
          case FieldKind.link:
            if (others[f.linkTemplate] case final x? when x.id != n.id) {
              n.data[f.key] = x.id;
            }
          default:
        }
      }
      n.text = 'Описание с несколькими словами.\nВторая строка описания.';
      if (t?.id == 'title') {
        n.data['kind'] = 'Аниме';
        applyParts(n, [
          TitlePart(count: 12, year: '2017'),
          TitlePart(count: 13, year: '2019'),
          TitlePart(kind: 'OVA / спешл', count: 3, year: '2020'),
        ]);
      }
      if (t?.id == 'story') {
        addParts(
          n,
          findParts('Том 1\nГлава 1\nРаз два три.\nГлава 2\nЧетыре пять.'),
          DateTime(2026, 12, 20),
        );
      }
      await v.save(n);
      for (var i = 0; i < 3; i++) {
        final a = await v.addFileAttachment(
          n,
          image!,
          kind: AttachmentKind.image,
          name: 'Фото $i',
        );
        if (i < 2) n.gallery = [...n.gallery, a.id];
      }
      await v.addLink(n, 'https://example.org/page', name: 'Ссылка');
      for (final x in others.values.take(3)) {
        if (x.id != n.id) await v.addRelation(n, 'friend', x);
      }
      await v.save(n);
      return n;
    });

    for (final id in ['title', 'character', 'group', 'story']) {
      others[id] = await make(templateById(id), true, NodeType.note);
    }

    NavigatorState nav() =>
        tester.state<NavigatorState>(find.byType(Navigator).first);
    Future<void> home() async {
      for (var i = 0; i < 12 && nav().canPop(); i++) {
        nav().popUntil((r) => r.isFirst);
        await settle(5);
      }
    }

    BuildContext ctx() => tester.element(find.byType(Scaffold).first);
    final targets = <(String, Future<void> Function())>[];
    void note(String name, NoteTemplate? t, bool full, NodeType type) {
      Node? n;
      targets.add((
        name,
        () async {
          var x = n == null ? null : v.get(n!.id);
          if (x == null || x.deletedAt != null) {
            x = n = await make(t, full, type);
          }
          unawaited(openNode(ctx(), x));
        },
      ));
    }

    for (final t in templates) {
      note('${t.id} пустая', t, false, NodeType.note);
      note('${t.id} полная', t, true, NodeType.note);
    }
    for (final t in [
      NodeType.note,
      NodeType.checklist,
      NodeType.account,
      NodeType.person,
      NodeType.folder,
    ]) {
      note('${t.name} пустая', null, false, t);
      if (t != NodeType.folder) note('${t.name} полная', null, true, t);
    }
    for (final d in drawerItems) {
      // The way out of the screen must not be waited for.
      targets.add((
        'меню ${d.id}',
        () async {
          d.open(ctx());
        },
      ));
    }
    for (final s in SettingsSection.values) {
      targets.add((
        'настройки ${s.name}',
        () async => unawaited(
          Navigator.push(
            ctx(),
            MaterialPageRoute<void>(builder: (_) => SettingsScreen(section: s)),
          ),
        ),
      ));
    }
    targets.add(('главная', () async {}));

    /// Pressed with everything it starts being watched.
    Future<void> press(Element e) async {
      final box = e.renderObject;
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final at = box.localToGlobal(box.size.center(Offset.zero));
      final done = Completer<void>();
      runZonedGuarded(
        () async {
          await tester.tapAt(at);
          if (!done.isCompleted) done.complete();
        },
        (e, st) {
          problem(e, st, 'async');
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future;
      await settle();
    }

    var presses = 0;
    // The same sheet opens from many places: looked through once.
    final walked = <String>{};
    for (final (i, (name, open)) in targets.indexed) {
      if (i % shards != shard) continue;
      if (only.isNotEmpty && !name.contains(only)) continue;
      final watch = Stopwatch()..start();
      where = name;
      Future<bool> fresh() async {
        await home();
        if (!app.isUnlocked) {
          say('?? $where: заперто');
          return false;
        }
        await open();
        await settle(8);
        return true;
      }

      if (!await fresh()) return;
      if (shots.isNotEmpty) {
        for (var p = 0; p < 3; p++) {
          await _shot(tester, '$shots/${name.replaceAll(' ', '_')}_$p.png');
          final list = find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          );
          if (list.evaluate().isEmpty) break;
          final at = tester.state<ScrollableState>(list.first).position;
          if (at.pixels >= at.maxScrollExtent - 1) break;
          at.jumpTo((at.pixels + 1200).clamp(0, at.maxScrollExtent));
          await settle(4);
        }
        continue;
      }
      final labels = [for (final e in pressables(tester)) _label(e)];
      final alike = <String, int>{};
      for (var k = 0; k < labels.length; k++) {
        // Of a row of like chips two are enough.
        final near = labels[k].split('"').first;
        final many = alike[near] = (alike[near] ?? 0) + 1;
        if (near.startsWith('^') && many > 6) continue;
        where = '$name → ${labels[k]}';
        if (!await fresh()) return;
        final now = pressables(tester);
        if (k >= now.length) break;
        final before = {for (final e in now) _label(e)};
        await press(now[k]);
        presses++;
        // What it opened: each button there once.
        final then = [
          for (final e in pressables(tester))
            if (!before.contains(_label(e))) _label(e),
        ];
        final top = where;
        final sheet = [for (final t in then) t.replaceAll(RegExp(r'\d'), '')];
        if (!walked.add(sheet.join('|'))) continue;
        for (var j = 0; j < then.length && j < 20; j++) {
          where = '$top → ${then[j]}';
          if (!await fresh()) return;
          final a = pressables(tester);
          if (k >= a.length) break;
          await press(a[k]);
          final b = [
            for (final e in pressables(tester))
              if (_label(e) == then[j]) e,
          ];
          if (b.isEmpty) continue;
          await press(b.first);
          presses++;
        }
      }
      say('-- $name: ${labels.length}, ${watch.elapsed.inSeconds} с');
    }
    say('КОНЕЦ, нажатий $presses');
    FlutterError.onError = wasOn;
    await home();
  }, timeout: const Timeout(Duration(hours: 6)));
}
