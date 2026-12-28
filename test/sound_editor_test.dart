import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/editor/sound_edit.dart';
import 'package:notty/editor/sound_editor_screen.dart';
import 'package:notty/editor/time_pad.dart';

import 'fakes.dart';

/// Words of half a second with pauses of a second, 6 s.
Future<File> speech(FakeServices s, String name, {int secs = 6}) async {
  final n = secs * soundRate, out = Int16List(n * 2);
  for (var i = 0; i < n; i++) {
    final t = i / soundRate;
    final v = t % 1.5 < 0.5
        ? 12000 *
              math.sin(2 * math.pi * 220 * t) *
              math.sin(math.pi * 2 * (t % 1.5))
        : 0.0;
    out[i * 2] = out[i * 2 + 1] = v.round();
  }
  return File('${(await s.tempDir()).path}/$name')
      .writeAsBytes(Uint8List.sublistView(out));
}

/// Screens for looking through: set NOTTY_SHOTS to a folder.
var _n = 0;
Future<void> shot(WidgetTester tester, String name) async {
  await pumpIo(tester, rounds: 3);
  final dir = Platform.environment['NOTTY_SHOTS'];
  if (dir == null) return;
  final ro = tester.binding.renderViews.first;
  await tester.runAsync(() async {
    final img = await (ro.debugLayer! as OffsetLayer).toImage(ro.paintBounds);
    final b = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/s${(_n++).toString().padLeft(2, '0')}_$name.png')
        .writeAsBytesSync(b!.buffer.asUint8List());
  });
}

Future<void> _fonts() async {
  const dir = '/opt/sdk/flutter/bin/cache/artifacts/material_fonts';
  if (Platform.environment['NOTTY_SHOTS'] == null) return;
  for (final (f, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
  ]) {
    final l = FontLoader(f)
      ..addFont(
        Future.value(
          ByteData.sublistView(File('$dir/$file').readAsBytesSync()),
        ),
      );
    await l.load();
  }
}

Future<(Vault, FakeServices, Node, Attachment)> sound(
  WidgetTester tester,
) async {
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(_fonts);
  final (app, services) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  final n = await io(tester, () async {
    final n = await v.createNode(NodeType.note, null, title: 'Голоса');
    for (final name in ['Речь.mp3', 'Песня.mp3']) {
      await v.addFileAttachment(
        n,
        await speech(services, name),
        kind: AttachmentKind.audio,
        name: name,
      );
    }
    return n;
  });
  await tester.pumpAndSettle();
  return (v, services, n, n.attachments.first);
}

void main() {
  SoundEditorScreenState state(WidgetTester t) =>
      t.state(find.byType(SoundEditorScreen));

  Future<void> open(WidgetTester tester, Node n, Attachment a) async {
    unawaited(editSound(tester.element(find.byType(Scaffold).last), n, a));
    await pumpUntil(tester, find.byKey(const Key('soundWave')));
    await pumpIo(tester, rounds: 5);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    await tester.ensureVisible(f);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(f);
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Chooses from [a] to [b] seconds of what is in view (the whole).
  Future<void> choose(WidgetTester tester, double a, double b) async {
    final r = tester.getRect(find.byKey(const Key('soundWave')));
    final per = r.width / (state(tester).edit.length / soundRate);
    // Not at the very middle of a pan: past the slop at once.
    final g = await tester.startGesture(Offset(r.left + a * per, r.center.dy));
    await g.moveBy(Offset((b - a) * per / 2, 0));
    await g.moveBy(Offset((b - a) * per / 2, 0));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await pumpIo(t, rounds: 5);
      await t.pump(const Duration(seconds: 1));
    }
  }

  test('a held button goes faster and faster', () {
    expect(HoldButton.stepsAt(0, 100), 1);
    expect(HoldButton.stepsAt(10, 100), 5);
    expect(HoldButton.stepsAt(40, 100), 100);
    expect(HoldButton.stepsAt(40, 20), 20);
  });

  testWidgets(
    'what is chosen stays after a tap aside; the time is set on wheels',
    (tester) async {
      final (_, _, n, a) = await sound(tester);
      await open(tester, n, a);
      await choose(tester, 1, 3);
      Text length() => tester.widget<Text>(find.byKey(const Key('selLength')));
      final was = length().data;
      final r = tester.getRect(find.byKey(const Key('soundWave')));
      await tester.tapAt(Offset(r.right - 20, r.center.dy));
      await tester.pump(const Duration(milliseconds: 400));
      expect(length().data, was);
      // Nor by a finger that slipped a little.
      final g = await tester.startGesture(Offset(r.right - 60, r.center.dy));
      await g.moveBy(const Offset(22, 0));
      await g.moveBy(const Offset(10, 0));
      await g.up();
      await tester.pump(const Duration(milliseconds: 400));
      expect(length().data, was);

      Text shown(String key) => tester.widget<Text>(
        find.descendant(
          of: find.byKey(Key('type_$key')),
          matching: find.byType(Text),
        ),
      );
      Future<void> turn(String wheel, int rows) async {
        for (var i = 0; i < rows.abs(); i++) {
          // The number above the middle one, or below it, comes to the middle.
          await tester.tapAt(
            tester.getTopLeft(find.byKey(Key(wheel))) +
                Offset(44, rows > 0 ? 130 : 26),
          );
          await settle(tester);
        }
      }

      // The time there is stays, only one part of it changes.
      final to = shown('to').data!;
      await tap(tester, 'type_to');
      await settle(tester);
      expect(find.byKey(const Key('wheelMin')), findsNothing);
      await turn('wheelSec', 1);
      await shot(tester, 'wheels');
      await tap(tester, 'padDone');
      int hundredths(String s) =>
          int.parse(s.split(':').last.replaceAll('.', ''));
      expect(hundredths(shown('to').data!), hundredths(to) + 100);

      // A number can be typed too; past the end it does not go and says so.
      await tap(tester, 'type_length');
      await settle(tester);
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const Key('wheelSec'))) +
            const Offset(44, 78),
      );
      await settle(tester);
      await tester.enterText(find.byKey(const Key('typed_сек')), '59');
      await settle(tester);
      expect(
        tester.widget<FilledButton>(find.byKey(const Key('padDone'))).onPressed,
        isNull,
      );
      expect(find.textContaining('Весь звук'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('typed_сек')), '2');
      await settle(tester);
      await tap(tester, 'padDone');
      expect(length().data, startsWith('0:02.'));

      // Held, + runs: far more than a hundredth a beat.
      final from = hundredths(shown('from').data!);
      final h = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('selFromMore'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await h.up();
      await settle(tester);
      expect(hundredths(shown('from').data!), greaterThan(from + 30));
      await shot(tester, 'typed');
      await tap(tester, 'selOff');
      expect(find.byKey(const Key('selLength')), findsNothing);
      await tester.tap(find.byIcon(Icons.close).first);
      await settle(tester);
    },
  );

  testWidgets('cut, undo, replace, open again, bring back', (tester) async {
    final (v, _, n, a) = await sound(tester);
    await open(tester, n, a);
    final s = state(tester);
    await shot(tester, 'open');
    await choose(tester, 1.5, 3);
    await shot(tester, 'chosen');
    await tap(tester, 'soundCut');
    expect(s.edit.length / soundRate, closeTo(4.5, 0.15));
    await tap(tester, 'editorUndo');
    expect(s.edit.length, seconds(6));
    await tap(tester, 'editorRedo');

    // A piece of it louder and slower.
    await choose(tester, 0, 1.5);
    await tap(tester, 'tool_volume');
    await tester.drag(
      find.byKey(const Key('soundVolume')),
      const Offset(60, 0),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.edit.line.first.volume, greaterThan(1));
    expect(s.edit.line.last.volume, 1);
    await shot(tester, 'volume');
    await tap(tester, 'tool_speed');
    final was = s.edit.length;
    await tester.drag(
      find.byKey(const Key('soundSpeed')),
      const Offset(-40, 0),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.edit.length, greaterThan(was));
    await shot(tester, 'speed');
    final len = s.edit.length;

    await tap(tester, 'editorSave');
    await tester.pumpAndSettle();
    await tap(tester, 'saveReplace');
    await pumpUntil(tester, find.text('Голоса'));
    await pumpIo(tester, rounds: 100);
    final now = n.attachments.first;
    expect((now.id, now.name), (a.id, 'Речь.m4a'));
    expect(now.size, len * 4);

    // It opens with all its steps, over the untouched file.
    await open(tester, n, now);
    expect(state(tester).edit.length, len);
    await tap(tester, 'editorClose');
    await pumpIo(tester);
    await io(tester, () => revertFile(v, now));
    expect(n.attachments.first.size, a.size);
    expect(n.attachments.first.name, 'Речь.mp3');
    await settle(tester);
  });

  testWidgets('a piece hushed, kept apart; speech made better; again', (
    tester,
  ) async {
    final (_, _, n, a) = await sound(tester);
    await open(tester, n, a);
    final s = state(tester);
    await shot(tester, 'plain');
    await choose(tester, 1, 3);
    await tap(tester, 'soundHush');
    expect([for (final p in s.edit.line) p.volume], [1, 0, 1]);
    expect(find.text('Вернуть звук'), findsOneWidget);
    await shot(tester, 'hushed');
    await tap(tester, 'soundHush');
    expect(s.edit.line.every((p) => p.volume == 1), isTrue);

    final len = s.edit.length, had = n.attachments.length;
    await tap(tester, 'soundApart');
    for (var i = 0; i < 60 && n.attachments.length == had; i++) {
      await pumpIo(tester, rounds: 5);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(n.attachments, hasLength(had + 1));
    expect(n.attachments.last.kind, AttachmentKind.audio);
    // The sound being edited is as it was.
    expect(s.edit.length, len);
    for (var i = 0; i < 40 && s.busy != null; i++) {
      await pumpIo(tester, rounds: 5);
    }
    expect(s.busy, isNull);

    await tap(tester, 'tool_clean');
    await tap(tester, 'soundVoice');
    expect(s.edit.noise, 0.5);
    expect(s.edit.eq, eqReady['Голос чётче']);
    await shot(tester, 'clean');
    await tap(tester, 'tool_speed');
    await tap(tester, 'selOff');
    await tap(tester, 'chip_×2');
    expect(s.edit.length / len, closeTo(0.5, 0.01));
    await shot(tester, 'speed');

    // Played to the end, it begins again.
    await tap(tester, 'soundLoop');
    await tap(tester, 'soundPlay');
    for (var i = 0; i < 60; i++) {
      await pumpIo(tester, rounds: 2);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await tap(tester, 'soundPlay');
    await tap(tester, 'editorClose');
    await tester.pumpAndSettle();
    await tap(tester, 'leaveDrop');
    await settle(tester);
  });

  testWidgets('clean, effects, another sound over it, playing, ringtone', (
    tester,
  ) async {
    final (v, services, n, a) = await sound(tester);
    await open(tester, n, a);
    final s = state(tester);
    await tap(tester, 'tool_clean');
    await shot(tester, 'clean');
    await tap(tester, 'soundQuiet');
    expect(s.edit.length / soundRate, closeTo(2.8, 0.2));
    await tap(tester, 'tool_eq');
    await tap(tester, 'chip_Голос чётче');
    expect(s.edit.eq, eqReady['Голос чётче']);
    await shot(tester, 'eq');
    await tap(tester, 'tool_effects');
    await tap(tester, 'soundBack');
    expect(s.edit.line.every((p) => p.back), isTrue);
    await shot(tester, 'effects');

    await tap(tester, 'tool_add');
    await shot(tester, 'add');
    await tap(tester, 'addOver');
    await pumpUntil(
      tester,
      find.byKey(Key('pickSound_${n.attachments[1].id}')),
    );
    await tap(tester, 'pickSound_${n.attachments[1].id}');
    await pumpUntil(tester, find.byKey(const Key('overLane_0')));
    expect(s.edit.over.single.at, 0);
    await tester.drag(find.byKey(const Key('overLane_0')), const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.edit.over.single.at, greaterThan(seconds(0.3)));
    await shot(tester, 'over');

    await tap(tester, 'soundPlay');
    for (
      var i = 0;
      i < 200 && find.byIcon(Icons.pause).evaluate().isEmpty;
      i++
    ) {
      await pumpIo(tester, rounds: 2);
    }
    // To the end by itself.
    for (
      var i = 0;
      i < 60 && find.byIcon(Icons.pause).evaluate().isNotEmpty;
      i++
    ) {
      await pumpIo(tester, rounds: 5);
    }
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(services.pcmHeard, s.edit.length);

    await tap(tester, 'tool_cut');
    await choose(tester, 0, 1);
    await tap(tester, 'soundRing');
    await pumpIo(tester, rounds: 150);
    expect(services.ringtones['Речь']! / 4 / soundRate, closeTo(1, 0.1));

    // Left for later: it is there next time; then dropped.
    await tap(tester, 'editorClose');
    await tester.pumpAndSettle();
    await tap(tester, 'leaveKeep');
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SoundEditorScreen), findsNothing);
    await open(tester, n, a);
    expect(state(tester).edit.over, hasLength(1));
    expect(state(tester).edit.length, s.edit.length);
    await tap(tester, 'editorClose');
    await tester.pumpAndSettle();
    await tap(tester, 'leaveDrop');
    await pumpIo(tester);
    expect(await io(tester, () => v.readEdit(a.id, draft: true)), isNull);
    expect(n.attachments, hasLength(2));
    await settle(tester);
  });
}
