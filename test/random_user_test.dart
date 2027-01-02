import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';

import 'every_screen.dart';
import 'fakes.dart';
import 'helpers.dart';

/// Someone who taps anywhere, twice, holds, writes nonsense and goes back:
/// what nobody thought of writing a test for. The same number goes the same
/// way, so what was found can be gone through again:
///
///     SEEDS=17 flutter test test/random_user_test.dart
///
/// SEEDS: numbers or «5-9»; STEPS: how many steps each makes.
final _nonsense = [
  '',
  ' ',
  '0',
  '-5',
  '12,5',
  '99999999999999999999',
  'ё',
  '😀👨‍👩‍👧',
  'а\nб\n\nв',
  '[[нет такой]]',
  '<b>\\"\'%s{}',
  'Ж' * 300,
];

List<int> _seeds() {
  final s = Platform.environment['SEEDS'];
  if (s == null) return [1, 2, 3];
  return [
    for (final x in s.split(','))
      if (x.split('-') case [final a, final b])
        for (var i = int.parse(a); i <= int.parse(b); i++) i
      else
        int.parse(x),
  ];
}

/// What must be so whatever was tapped.
String? _wrongIn(Vault v) {
  for (final n in v.everyNote) {
    if (n.parentId != null && v.get(n.parentId!) == null) {
      return 'заметка без папки: ${n.title}';
    }
    final ids = [for (final a in n.attachments) a.id];
    if (ids.toSet().length != ids.length) return 'вложение дважды: ${n.title}';
    if (n.rating < 0 || n.rating > 10) return 'оценка ${n.rating}';
    final ch = [for (final c in chaptersOf(n)) c.id];
    if (ch.toSet().length != ch.length) return 'глава дважды: ${n.title}';
    try {
      Node.fromJson(n.toJson());
    } catch (e) {
      return 'не читается обратно: ${n.title} $e';
    }
  }
  return null;
}

/// What a notebook holds. «skip2» only says an old note was looked through
/// once: kept with the next change of it.
Map<String, String> _whole(Vault v) => {
  for (final n in v.everyNote)
    n.id: jsonEncode(n.toJson()).replaceAll(',"skip2":true', ''),
};

/// Where two texts part.
String _differs(String? a, String? b) {
  if (a == null || b == null) return a == null ? 'появилась $b' : 'пропала $a';
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  String at(String s) =>
      s.substring(max(0, i - 60), min(s.length, i + 90)).replaceAll('\n', ' ');
  return '\n  было  …${at(a)}\n  стало …${at(b)}';
}

/// Small screens, big letters, other views: most faults need one or two such
/// things together, so each pair comes up within a dozen of numbers.
const _screens = [
  Size(360, 700),
  Size(320, 568),
  Size(412, 915),
  Size(800, 360),
];
const _letters = [1.0, 1.3, 1.6];

void main() => randomUsers(_seeds());

void randomUsers(List<int> seeds) {
  final steps = int.parse(Platform.environment['STEPS'] ?? '60');
  for (final seed in seeds) {
    testWidgets('random user $seed', (t) async {
      late bool letters;
      await t.runAsync(() async {
        letters = await loadLetters('Roboto', [
          'Roboto-Regular.ttf',
          'Roboto-Medium.ttf',
          'Roboto-Bold.ttf',
        ]);
        await loadLetters('MaterialIcons', ['MaterialIcons-Regular.otf']);
      });
      final (app, _) = await startApp(t);
      await setupVault(t);
      final v = app.vault;
      final dir = (await t.runAsync(tempDir))!;
      final shut = await io(t, () => v.createFolder(null, 'С паролем'));
      unawaited(v.setFolderPassword(shut.id, 'xyzt'));
      for (var i = 0; i < 100 && !shut.isLocked; i++) {
        await pumpIo(t);
      }
      final notes = await io(t, () async {
        final l = await fillNotebook(v, dir, shut);
        final comic = await v.createNode(
          NodeType.note,
          null,
          title: 'Комикс',
          template: 'title',
        );
        comic.data['kind'] = 'Манга';
        setChapters(comic, [
          for (final (i, no) in ['0', '1', '2', '2.5', '', ''].indexed)
            Chapter(id: 'c$i', number: no, name: no.isEmpty ? 'Экстра $i' : ''),
        ]);
        await v.save(comic);
        return [...l, comic];
      });
      t.view.physicalSize = _screens[seed % _screens.length];
      t.platformDispatcher.textScaleFactorTestValue =
          _letters[seed % _letters.length];
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpAndSettle();

      final r = Random(seed);
      final way = <String>[], wrong = <String>{};
      // What does not fit: no reason to stop, told by its place.
      final tight = <String>{};
      final was = FlutterError.onError;
      FlutterError.onError = (d) {
        final said = d.exceptionAsString().split('\n').first;
        if (!letters && said.contains('overflowed')) return;
        if (said.contains('overflowed')) {
          final at = RegExp(r'notes-app/(lib/\S+\.dart:\d+)').firstMatch('$d');
          tight.add('${at?[1] ?? '$d'} $said, шаг ${way.length}');
          return;
        }
        final at = RegExp(r'package:notty/([\w/]+\.dart:\d+)').firstMatch('$d');
        if (wrong.length > 3) return;
        wrong.add('$said\n  ${at?[1] ?? '$d'.split('\n').take(25).join('\n')}');
      };

      Future<void> settle() async {
        await pumpIo(t, rounds: 3);
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 150));
        }
      }

      Finder touchable() => find
          .byWidgetPredicate(
            (w) =>
                w is InkWell && (w.onTap != null || w.onLongPress != null) ||
                w is GestureDetector && w.onTap != null,
          )
          .hitTestable();
      NavigatorState nav() => t.state(find.byType(Navigator).first);

      String name(Finder f) {
        final e = f.evaluate().first;
        final words = find.descendant(of: f, matching: find.byType(RichText));
        final s = [
          for (final x in words.evaluate().take(2))
            (x.widget as RichText).text.toPlainText(),
        ].join(' ');
        String key = '';
        e.visitAncestorElements((a) {
          if (a.widget.key case ValueKey(:final value)) key = '$value';
          return key.isEmpty && a.widget is! Scaffold;
        });
        return '[$key] ${s.length > 40 ? s.substring(0, 40) : s}';
      }

      // Anywhere to begin from: a note of some kind, or the first screen.
      if (seed % 3 != 0) {
        final n = notes[r.nextInt(notes.length)];
        way.add('открыть «${n.template?.name ?? n.type}»');
        unawaited(openNode(t.element(find.byType(Scaffold).first), n));
        await settle();
      }
      for (var i = 0; i < steps && wrong.isEmpty; i++) {
        if (!app.isUnlocked) break;
        final all = touchable();
        final count = all.evaluate().length;
        final what = r.nextInt(20);
        final fields = find.byType(EditableText).hitTestable();
        try {
          if (what < 2 || count == 0) {
            way.add('назад');
            await t.binding.handlePopRoute();
          } else if (what < 4) {
            final lists = find.byType(Scrollable).hitTestable();
            if (lists.evaluate().isEmpty) continue;
            way.add('листать');
            await t.drag(
              lists.at(r.nextInt(lists.evaluate().length)),
              Offset(r.nextInt(5) == 0 ? 200 : 0, r.nextBool() ? -350 : 350),
              warnIfMissed: false,
            );
          } else if (what < 7 && fields.evaluate().isNotEmpty) {
            final s = _nonsense[r.nextInt(_nonsense.length)];
            way.add('написать ${s.length > 12 ? s.substring(0, 12) : s}');
            await t.enterText(
              fields.at(r.nextInt(fields.evaluate().length)),
              s,
            );
          } else {
            final f = all.at(r.nextInt(count));
            final n = name(f);
            // The sample of a voice: there is nothing to sound with here.
            if (n.startsWith('[voiceHear_')) continue;
            if (what < 9) {
              way.add('держать $n');
              await t.longPress(f, warnIfMissed: false);
            } else if (what < 12) {
              way.add('дважды $n');
              final at = t.getCenter(f);
              await t.tapAt(at);
              await t.pump(const Duration(milliseconds: 60));
              await t.tapAt(at);
            } else {
              way.add('нажать $n');
              await t.tap(f, warnIfMissed: false);
            }
          }
          await settle();
        } catch (e, s) {
          final at = RegExp(r'package:notty/\S+').firstMatch('$s');
          wrong.add('$e\n  ${at?[0] ?? s}');
        }
        for (Object? e = t.takeException(); e != null; e = t.takeException()) {
          wrong.add('$e');
        }
        if (app.isUnlocked) {
          if (_wrongIn(v) case final x?) wrong.add(x);
        }
        if (find.byType(Navigator).evaluate().isEmpty) break;
      }
      if (app.isUnlocked && find.byType(Navigator).evaluate().isNotEmpty) {
        nav().popUntil((r) => r.isFirst);
      }
      await settle();
      // What is seen is what is kept: read anew, the notebook is the same.
      if (wrong.isEmpty && app.isUnlocked) {
        final had = _whole(app.vault);
        try {
          await relock(t, app);
          final has = _whole(app.vault);
          for (final id in {...had.keys, ...has.keys}) {
            if (had[id] != has[id]) {
              wrong.add('после входа другое: ${_differs(had[id], has[id])}');
              break;
            }
          }
        } catch (e) {
          wrong.add('вход заново: $e');
        }
      }
      FlutterError.onError = was;
      if (Platform.environment['WAY'] != null) debugPrint(way.join('\n'));
      expect(
        [...wrong, ...tight],
        isEmpty,
        reason:
            'SEEDS=$seed, шаг ${way.length}\n'
            '${way.skip(max(0, way.length - 14)).join('\n')}\n\n'
            '${[...wrong, ...tight].join('\n')}',
      );
      // Works begun on the way come to their end.
      await t.pump(const Duration(minutes: 20));
    });
  }
}
