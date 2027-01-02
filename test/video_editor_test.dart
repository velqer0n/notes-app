import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/editor/sound_edit.dart' show soundRate, seconds;
import 'package:notty/editor/sound_editor_screen.dart' show revertFile;
import 'package:notty/editor/video_edit.dart';
import 'package:notty/editor/video_editor_screen.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fakes.dart';

/// Screens for looking through: set NOTTY_SHOTS to a folder, and
/// NOTTY_FRAME to a picture for the video.
var _n = 0;
Future<void> shot(WidgetTester tester, String name) async {
  await pumpIo(tester, rounds: 3);
  final dir = Platform.environment['NOTTY_SHOTS'];
  if (dir == null) return;
  final ro = tester.binding.renderViews.first;
  await tester.runAsync(() async {
    final img = await (ro.debugLayer! as OffsetLayer).toImage(ro.paintBounds);
    final b = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/v${(_n++).toString().padLeft(2, '0')}_$name.png')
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

Future<File> _video(FakeServices s, String name, int secs) async {
  final b = Uint8List(secs * soundRate * 4)..setAll(0, 'VID1'.codeUnits);
  return File('${(await s.tempDir()).path}/$name').writeAsBytes(b);
}

/// A note with two videos, 8 s and 4 s, a photo and a sound.
Future<(Vault, FakeServices, Node)> start(WidgetTester tester) async {
  VideoPlayerPlatform.instance = FakeVideo();
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(_fonts);
  final (app, services) = await startApp(tester);
  await setupVault(tester);
  if (Platform.environment['NOTTY_FRAME'] case final f?) {
    services.frame = File(f);
    final img = (await tester.runAsync(() async {
      final c = await ui.instantiateImageCodec(File(f).readAsBytesSync());
      return (await c.getNextFrame()).image;
    }))!;
    FakeVideo.look = RawImage(image: img, fit: BoxFit.fill);
  }
  final v = app.vault;
  final n = await io(tester, () async {
    final n = await v.createNode(NodeType.note, null, title: 'Бои');
    for (final (name, secs, kind) in [
      ('Бой.mp4', 8, AttachmentKind.video),
      ('Финал.mp4', 4, AttachmentKind.video),
      ('Тема.mp3', 20, AttachmentKind.audio),
    ]) {
      await v.addFileAttachment(
        n,
        await _video(services, name, secs),
        kind: kind,
        name: name,
      );
    }
    await v.addFileAttachment(
      n,
      services.frame ??
          await writeImage(
            '${(await services.tempDir()).path}/Кадр.bmp',
            0xAA5533,
          ),
      kind: AttachmentKind.image,
      name: 'Кадр.png',
    );
    return n;
  });
  await tester.pumpAndSettle();
  return (v, services, n);
}

void main() {
  VideoEditorScreenState state(WidgetTester t) =>
      t.state(find.byType(VideoEditorScreen));

  Future<void> ready(WidgetTester tester) async {
    await pumpUntil(tester, find.byKey(const Key('videoStrip')));
    await pumpIo(tester, rounds: 20);
  }

  Future<void> open(WidgetTester tester, Node n, Attachment a) async {
    unawaited(editVideo(tester.element(find.byType(Scaffold).last), n, a));
    await ready(tester);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    await tester.ensureVisible(f);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(f);
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Taps the strip [secs] after its line; the whole fits at first.
  Future<void> goTo(WidgetTester tester, double secs) async {
    final s = state(tester);
    // Each call may only go as far as the strip is seen.
    for (var i = 0; i < 40; i++) {
      final now = s.at / soundRate;
      if ((now - secs).abs() < 0.03) break;
      final r = tester.getRect(find.byKey(const Key('videoStrip')));
      final x = r.center.dx + (secs - now) * soundRate / s.samplesPerPixel;
      await tester.tapAt(Offset(x.clamp(r.left + 2, r.right - 2), r.top + 40));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(s.at / soundRate, closeTo(secs, 0.06));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await pumpIo(t, rounds: 5);
      await t.pump(const Duration(seconds: 1));
    }
  }

  /// Until the editor has done what it was told.
  Future<void> calm(WidgetTester t) async {
    for (var i = 0; i < 100; i++) {
      await pumpIo(t, rounds: 10);
      await t.pump(const Duration(milliseconds: 300));
      if (state(t).busy == null && i > 1) return;
    }
    fail('still «${state(t).busy}»');
  }

  Future<void> back(WidgetTester t) async {
    for (
      var i = 0;
      i < 100 && find.byType(VideoEditorScreen).evaluate().isNotEmpty;
      i++
    ) {
      await pumpIo(t, rounds: 10);
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.byType(VideoEditorScreen), findsNothing);
  }

  testWidgets('cut the middle, speed, colour, text, music; replace; revert', (
    tester,
  ) async {
    final (v, services, n) = await start(tester);
    final a = n.attachments.first;
    await open(tester, n, a);
    final s = state(tester);
    await shot(tester, 'open');

    await goTo(tester, 2);
    await tap(tester, 'clipMark');
    await goTo(tester, 5);
    await shot(tester, 'marked');
    await tap(tester, 'markCut');
    expect(s.edit.length / soundRate, closeTo(5, 0.15));
    expect(s.edit.line, hasLength(2));
    await tap(tester, 'editorUndo');
    expect(s.edit.length, seconds(8));
    await tap(tester, 'editorRedo');

    await goTo(tester, 3);
    await tap(tester, 'videoTool_speed');
    await tap(tester, 'chip_2×');
    expect(s.edit.line.last.speed, 2);
    expect(s.edit.line.first.speed, 1);
    await tap(tester, 'speedRamp');
    expect(s.edit.line.last.speedTo, isNotNull);
    await shot(tester, 'speed');
    await tap(tester, 'speedRamp');
    await tap(tester, 'clipBack');
    await pumpIo(tester, rounds: 20);
    expect(services.turned, hasLength(1));
    expect(s.busy, isNull);

    await tap(tester, 'videoTool_color');
    await shot(tester, 'color');
    await tap(tester, 'chip_Сочный');
    await tap(tester, 'toAll');
    expect(s.edit.line.every((c) => c.look.filter.isNotEmpty), isTrue);
    await shot(tester, 'mono');

    await tap(tester, 'videoTool_text');
    await shot(tester, 'text');
    await tap(tester, 'videoText');
    await tester.enterText(find.byKey(const Key('layerText')), 'Банкай!');
    await tap(tester, 'layerTextOk');
    await tester.pumpAndSettle();
    expect(s.edit.captions.single.layer.text, 'Банкай!');
    final was = s.edit.captions.single.layer.at;
    await tester.dragFrom(
      tester.getCenter(find.byKey(const Key('videoStage'))),
      const Offset(0, -40),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.edit.captions.single.layer.at.dy, lessThan(was.dy));
    await shot(tester, 'caption');
    await tap(tester, 'captionDone');

    await tap(tester, 'videoTool_sound');
    await tap(tester, 'musicAdd');
    await pumpUntil(
      tester,
      find.byKey(Key('pickSound_${n.attachments[2].id}')),
    );
    await shot(tester, 'pick_sound');
    await tap(tester, 'pickSound_${n.attachments[2].id}');
    await pumpUntil(tester, find.byKey(const Key('musicVolume')));
    expect(s.edit.music.single.end, lessThanOrEqualTo(s.edit.length + 10));
    await shot(tester, 'music');

    await tap(tester, 'videoTool_change');
    await goTo(tester, 2.4);
    await tap(tester, 'chip_Растворение');
    expect(s.edit.line[1].transit, Transit.melt);
    await pumpIo(tester, rounds: 10);
    await tap(tester, 'fadeOut');
    await tap(tester, 'videoPlay');
    await shot(tester, 'transit');

    final len = s.edit.length;
    await tap(tester, 'editorSave');
    await tester.pumpAndSettle();
    await shot(tester, 'options');
    await tap(tester, 'makeVideo');
    await tester.pumpAndSettle();
    await tap(tester, 'saveReplace');
    await back(tester);
    final spec = services.made.single;
    expect((spec['w'], spec['h']), (640, 360));
    // As good as the source: twice its bits for the same frame.
    expect(spec['bits'], 4000000);
    expect(spec['sound'], isNotNull);
    final clips = spec['clips']! as List;
    expect(clips, hasLength(2));
    expect((clips[1] as Map)['look'], isNotNull);
    // The last frame going away, the words, the dark at the end.
    expect(spec['covers'], hasLength(3));
    final now = n.attachments.first;
    expect((now.id, now.name), (a.id, 'Бой.mp4'));
    expect(now.size, closeTo(len * 4, 40));

    // It opens with all its steps, over the untouched file.
    await open(tester, n, now);
    expect(state(tester).edit.length, len);
    expect(state(tester).edit.captions.single.layer.text, 'Банкай!');
    await tap(tester, 'editorClose');
    await back(tester);
    await io(tester, () => revertFile(v, now));
    expect(n.attachments.first.size, a.size);
    await settle(tester);
  });

  testWidgets('to the line, carried by a long press, nearer, all screen', (
    tester,
  ) async {
    final (_, _, n) = await start(tester);
    await open(tester, n, n.attachments.first);
    final s = state(tester);
    await goTo(tester, 2);
    await tap(tester, 'cutBefore');
    expect(s.edit.length / soundRate, closeTo(6, 0.1));
    expect(s.at, 0);
    await goTo(tester, 5);
    await tap(tester, 'cutAfter');
    expect(s.edit.length / soundRate, closeTo(5, 0.1));
    await shot(tester, 'cut_panel');

    // Two clips: 1 s and 4 s; the first is carried over the second.
    await goTo(tester, 1);
    await tap(tester, 'clipSplit');
    final (a, b) = (s.edit.line[0].from, s.edit.line[1].from);
    final strip = tester.getRect(find.byKey(const Key('videoStrip')));
    await goTo(tester, 0.5);
    final per = s.samplesPerPixel;
    final g = await tester.startGesture(
      Offset(strip.center.dx, strip.top + 40),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await shot(tester, 'lifted');
    await g.moveTo(Offset(strip.right - 60, strip.top + 40));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect([for (final c in s.edit.line) c.from], [b, a]);
    expect(s.samplesPerPixel, per);
    await tap(tester, 'editorUndo');
    expect([for (final c in s.edit.line) c.from], [a, b]);

    await tap(tester, 'videoTool_frame');
    final mid = tester.getCenter(find.byKey(const Key('videoStage')));
    final f1 = await tester.startGesture(mid - const Offset(30, 0));
    final f2 = await tester.startGesture(mid + const Offset(30, 0), pointer: 7);
    await f1.moveBy(const Offset(-30, 0));
    await f2.moveBy(const Offset(30, 0));
    await tester.pump();
    await f1.up();
    await f2.up();
    await tester.pump(const Duration(milliseconds: 400));
    final c = s.edit.line[s.edit.clipAt(s.at)].crop;
    expect(c.width, lessThan(0.9));
    expect(c.width, closeTo(c.height, 0.001));
    await shot(tester, 'nearer');

    await tap(tester, 'videoGoTo');
    await tester.pumpAndSettle();
    expect(find.text('Перейти ко времени'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Перейти ко времени')), 200);
    await tester.pumpAndSettle();
    expect(s.at / soundRate, closeTo(2, 0.02));

    final small = tester.getRect(find.byKey(const Key('videoStage')));
    await tap(tester, 'videoBig');
    expect(find.byKey(const Key('videoStrip')), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('videoStage'))).width,
      greaterThanOrEqualTo(small.width),
    );
    await shot(tester, 'big');
    // «Назад» gives the panels back and does not leave.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('videoStrip')), findsOneWidget);
    await tap(tester, 'editorClose');
    await tester.pumpAndSettle();
    await tap(tester, 'leaveDrop');
    await back(tester);
    await settle(tester);
  });

  testWidgets('join, frame, take out; stays for later', (tester) async {
    final (v, services, n) = await start(tester);
    final a = n.attachments.first;
    await open(tester, n, a);
    final s = state(tester);
    await goTo(tester, 7);
    await tap(tester, 'clipAdd');
    await pumpUntil(tester, find.byKey(const Key('mediaFromPhone')));
    await tester.pump(const Duration(seconds: 1));
    await tap(tester, 'pickMedia_${n.attachments[3].id}');
    await tap(tester, 'pickMedia_${n.attachments[1].id}');
    await shot(tester, 'pick_media');
    await tap(tester, 'mediaPicked');
    await calm(tester);
    expect([for (final c in s.edit.line) c.photo], [false, true, false]);
    expect(s.edit.length, seconds(15));
    await shot(tester, 'joined');
    await tap(tester, 'clipLeft');
    expect(s.edit.line.first.photo, isTrue);
    await tap(tester, 'clipRight');

    await goTo(tester, 4);
    await tap(tester, 'clipFreeze');
    await calm(tester);
    expect(s.edit.line, hasLength(5));
    expect(s.edit.line[1].photo, isTrue);
    await tap(tester, 'editorUndo');

    await tap(tester, 'videoTool_frame');
    await tap(tester, 'cropOn');
    await tap(tester, 'chip_1:1');
    final c = s.edit.line[0].crop;
    expect(c.width * 16 / 9, closeTo(c.height, 0.01));
    // The picture does not move under the finger.
    final r = tester.getRect(find.byKey(const Key('videoStage')));
    expect(r.width / r.height, closeTo(16 / 9, 0.02));
    await tester.drag(find.byKey(const Key('cropFrame')), const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(s.edit.line[0].crop.left, greaterThan(c.left));
    expect(s.edit.line[0].crop.width, closeTo(c.width, 0.001));
    expect(tester.getRect(find.byKey(const Key('videoStage'))), r);
    await shot(tester, 'crop');
    await tap(tester, 'clipTurn');
    await tap(tester, 'cropOn');
    await tap(tester, 'chip_9:16');
    await shot(tester, 'tall');

    // Less than a second of it for the GIF.
    await tap(tester, 'videoTool_cut');
    await tap(tester, 'clipMark');
    await goTo(tester, 4.8);
    await tap(tester, 'videoTool_out');
    await shot(tester, 'out');
    for (final (key, kind) in [
      ('outFrame', AttachmentKind.image),
      ('outSound', AttachmentKind.audio),
      ('outGif', AttachmentKind.image),
    ]) {
      final had = n.attachments.length;
      await tap(tester, key);
      for (var i = 0; i < 100 && n.attachments.length == had; i++) {
        await pumpIo(tester, rounds: 10);
        await tester.pump(const Duration(milliseconds: 300));
      }
      await calm(tester);
      expect(n.attachments, hasLength(had + 1), reason: key);
      expect(n.attachments.last.kind, kind);
      expect(s.busy, isNull);
    }
    expect(n.attachments.last.name, endsWith('.gif'));

    // Something goes wrong while saving: the video is as it was.
    services.makes = 'error';
    await tap(tester, 'editorSave');
    await tester.pumpAndSettle();
    await tap(tester, 'makeVideo');
    await tester.pumpAndSettle();
    await tap(tester, 'saveReplace');
    await pumpIo(tester, rounds: 60);
    expect(s.busy, isNull);
    expect(n.attachments.first.size, a.size);
    expect(n.attachments.first.orig, isNull);

    await tap(tester, 'editorClose');
    await tester.pumpAndSettle();
    await tap(tester, 'leaveKeep');
    await back(tester);
    await open(tester, n, a);
    expect(state(tester).edit.line, hasLength(3));
    await tap(tester, 'editorClose');
    await tester.pumpAndSettle();
    await tap(tester, 'leaveDrop');
    await back(tester);
    expect(await io(tester, () => v.readEdit(a.id, draft: true)), isNull);
    await settle(tester);
  });

  testWidgets('several from the gallery become one new video', (tester) async {
    final (_, services, n) = await start(tester);
    unawaited(
      joinMedia(tester.element(find.byType(Scaffold).last), [
        (n, n.attachments[3]),
        (n, n.attachments[1]),
      ]),
    );
    await ready(tester);
    final s = state(tester);
    expect([for (final c in s.edit.line) c.photo], [true, false]);
    expect(s.edit.length, seconds(7));
    await shot(tester, 'gallery');
    await tap(tester, 'editorSave');
    await tester.pumpAndSettle();
    await tap(tester, 'makeVideo');
    await back(tester);
    expect(services.made, hasLength(1));
    final now = n.attachments.firstWhere((a) => a.name.startsWith('Кадр (2)'));
    expect((now.kind, now.name), (AttachmentKind.video, 'Кадр (2).mp4'));
    expect(n.attachments, hasLength(5));
    await settle(tester);
  });
}
