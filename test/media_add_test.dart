import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/media_add.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/media_gallery.dart';
import 'package:notty/ui/widgets/toasts.dart';

import 'fakes.dart';
import 'helpers.dart';

const _hd = VideoInfo(
  width: 1920,
  height: 1080,
  us: 60000000,
  fps: 30,
  bits: 0,
  sound: true,
);

BuildContext _ctx(WidgetTester t) => t.element(find.byType(Scaffold).first);

Future<File> _file(WidgetTester t, String name, List<int> b) async =>
    (await t.runAsync(() async {
      final dir = await tempDir();
      return File('${dir.path}/$name')..writeAsBytesSync(b);
    }))!;

Future<(Vault, FakeServices, Node, Node)> _start(WidgetTester tester) async {
  final (app, s) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  addTearDown(MediaAdder.instance.reset);
  final (a, b) = (await tester.runAsync(() async {
    return (
      await v.createNode(NodeType.note, null, title: 'Поездка'),
      await v.createNode(NodeType.note, null, title: 'Другая'),
    );
  }))!;
  await tester.pumpAndSettle();
  return (v, s, a, b);
}

Future<AddBatch> _add(
  WidgetTester t,
  Vault v,
  PlatformServices s,
  Node n,
  List<File> files, {
  int side = 0,
  List<VideoInfo?>? infos,
}) async {
  final b = (await t.runAsync(
    () => MediaAdder.instance.add(v, s, n, files, side: side, infos: infos),
  ))!;
  await waitAdded(t);
  return b;
}

void main() {
  test('only sizes really below the video are offered', () {
    // Light already: would not get lighter, stays as it is.
    expect(sideFor(_hd, 20 << 20, 720), 0);
    expect(sideFor(_hd, 200 << 20, 720), 720);
    // Not bigger than wished: the frame stays, the file gets lighter.
    expect(sideFor(_hd, 200 << 20, 1080), 1080);
    expect(sideFor(_hd, smallSize(_hd, 1080) * 3 ~/ 2, 1080), 0);
    expect(sideFor(null, 200 << 20, 720), 0);
  });

  testWidgets('photos and a video come in the background; repeats are told', (
    tester,
  ) async {
    final (v, s, a, b) = await _start(tester);
    final one = await _file(tester, 'one.png', _png);
    final clip = await _file(tester, 'clip.mp4', List.filled(5000, 7));
    await _add(tester, v, s, a, [one, clip]);
    expect(v.get(a.id)!.attachments.map((x) => x.kind), [
      AttachmentKind.image,
      AttachmentKind.video,
    ]);

    // The same photo once more: left out, and can be wanted after all.
    final again = await _file(tester, 'again.png', _png);
    await _add(tester, v, s, a, [again]);
    expect(v.get(a.id)!.attachments, hasLength(2));
    final toast = Toasts.instance.items.last;
    expect(toast.message, contains('уже есть'));
    toast.action!.onPressed();
    await waitAdded(tester);
    expect(v.get(a.id)!.attachments, hasLength(3));

    // In another note the file is shared, not stored twice.
    final other = await _file(tester, 'other.png', _png);
    final batch = await _add(tester, v, s, b, [other]);
    expect(batch.shared, 1);
    final ids = {for (final x in v.get(a.id)!.attachments) x.id};
    expect(ids, contains(v.get(b.id)!.attachments.single.id));
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('a file that fails stays to be tried again, others come', (
    tester,
  ) async {
    final (v, s, a, _) = await _start(tester);
    final gone = File('${(await tester.runAsync(tempDir))!.path}/gone.png');
    final one = await _file(tester, 'one.png', _png);
    await _add(tester, v, s, a, [gone, one]);
    expect(v.get(a.id)!.attachments, hasLength(1));
    final job = MediaAdder.instance.jobs.single;
    expect(job.state, AddState.failed);
    await tester.runAsync(() => gone.writeAsBytes([1, 2, 3]));
    MediaAdder.instance.retry(job);
    await waitAdded(tester);
    expect(v.get(a.id)!.attachments, hasLength(2));
    expect(MediaAdder.instance.jobs, isEmpty);

    // No room: said so, nothing half written.
    s.free = 1000;
    final big = await _file(tester, 'big.mp4', List.filled(9000, 3));
    await _add(tester, v, s, a, [big]);
    expect(MediaAdder.instance.jobs.single.error, contains('Мало места'));
    MediaAdder.instance.cancel(MediaAdder.instance.jobs.single);
    expect(MediaAdder.instance.jobs, isEmpty);
    expect(v.get(a.id)!.attachments, hasLength(2));
  });

  testWidgets('a smaller video is kept only when it is lighter', (
    tester,
  ) async {
    final (v, s, a, _) = await _start(tester);
    // Heavy enough for the size to be worth it: a short one.
    const short = VideoInfo(
      width: 1920,
      height: 1080,
      us: 1000,
      fps: 30,
      bits: 0,
      sound: true,
    );
    final clip = await _file(tester, 'a.mp4', List.filled(50000, 7));
    s.smallVideo = List.filled(9000, 1);
    await _add(tester, v, s, a, [clip], side: 720, infos: [short]);
    expect(s.smallSides, [720]);
    expect(v.get(a.id)!.attachments.single.size, 9000);
    final heavy = await _file(tester, 'b.mp4', List.filled(60000, 8));
    s.smallVideo = List.filled(70000, 1);
    await _add(tester, v, s, a, [heavy], side: 720, infos: [short]);
    expect(v.get(a.id)!.attachments.last.size, 60000);
  });

  testWidgets('the bar opens the gallery at once; big videos are asked about', (
    tester,
  ) async {
    final (v, s, a, _) = await _start(tester);
    unawaited(openNode(_ctx(tester), a));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    if (find.byKey(const Key('bar_image')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('viewToggle')));
      await tester.pumpAndSettle();
    }
    const short = VideoInfo(
      width: 3840,
      height: 2160,
      us: 1000,
      fps: 30,
      bits: 0,
      sound: true,
    );
    s
      ..infos['big.mp4'] = short
      ..smallVideo = List.filled(9000, 1)
      ..pickMany = 2
      ..images.addAll([
        await _file(tester, 'p.png', _png),
        await _file(tester, 'big.mp4', List.filled(200000, 7)),
      ]);
    await tester.tap(find.byKey(const Key('bar_image')));
    await pumpUntil(tester, find.byKey(const Key('videoSide_720')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('videoSide_1080')), findsOneWidget);
    expect(find.text('Видео 2160p'), findsOneWidget);
    await tester.tap(find.byKey(const Key('videoSide_1080')));
    await tester.pumpAndSettle();
    await waitAdded(tester);
    expect(v.get(a.id)!.attachments, hasLength(2));
    expect(s.smallSides, [1080]);
    // Remembered for the next ones.
    expect(v.settings.videoSide, 1080);
  });

  testWidgets('the ways to shrink a video say what becomes of it', (
    tester,
  ) async {
    final (_, s, a, _) = await _start(tester);
    s.infos['big.mp4'] = const VideoInfo(
      width: 1080,
      height: 1920,
      us: 1000,
      fps: 30,
      bits: 0,
      sound: true,
    );
    final f = await _file(tester, 'big.mp4', List.filled(200000, 7));
    unawaited(addFilesTo(_ctx(tester), a, [f]));
    await pumpUntil(tester, find.byKey(const Key('videoSide_720')));
    await tester.pumpAndSettle();
    expect(find.text('Сжать, останется 1080p'), findsOneWidget);
    expect(find.text('Сжать до 720p'), findsOneWidget);
    expect(find.text('качество не меняется'), findsOneWidget);
    expect(find.textContaining('чёткость почти та же'), findsOneWidget);
    expect(find.textContaining('картинка мельче'), findsOneWidget);
  });

  testWidgets('screen of the attachments: tabs, move with undo, caption', (
    tester,
  ) async {
    final (v, s, a, b) = await _start(tester);
    await _add(tester, v, s, a, [
      await _file(tester, 'one.png', _png),
      await _file(tester, 'two.png', [..._png, 0]),
      await _file(tester, 'doc.pdf', [1, 2, 3, 4]),
    ]);
    unawaited(
      Navigator.push(
        _ctx(tester),
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: ListView(
              children: [
                ListenableBuilder(
                  listenable: v,
                  builder: (_, _) => AttachmentsView(node: a, readOnly: true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // Adding is there while reading too.
    expect(find.byKey(const Key('attachAdd')), findsOneWidget);
    await tester.longPress(find.byKey(const Key('imageThumb_0')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Выбрано 1'), findsOneWidget);
    expect(find.text('Всё 3'), findsOneWidget);
    expect(find.text('Файлы 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notePickMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notePick_caption')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Закат в горах');
    await tester.tap(find.text('СОХРАНИТЬ').last);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final first = v.get(a.id)!.attachments.first;
    expect(first.caption, 'Закат в горах');
    expect(v.search('закат').map((n) => n.id), contains(a.id));

    // Two photos to the other note and back.
    await tester.tap(find.byKey(const Key('mediaKind_image')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(Key('gridTile_${first.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notePickAll')));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notePickMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notePick_move')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Другая'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(b.id)!.attachments, hasLength(2));
    expect(v.get(b.id)!.attachments.first.caption, 'Закат в горах');
    expect(v.get(a.id)!.attachments, hasLength(1));
    Toasts.instance.items.last.action!.onPressed();
    for (var i = 0; i < 20 && v.get(b.id)!.attachments.isNotEmpty; i++) {
      await pumpIo(tester);
    }
    await tester.pumpAndSettle();
    expect(v.get(b.id)!.attachments, isEmpty);
    expect(v.get(a.id)!.attachments, hasLength(3));
  });

  testWidgets('order is kept in the note and in the gallery', (tester) async {
    final (v, s, a, _) = await _start(tester);
    await _add(tester, v, s, a, [
      for (var i = 0; i < 3; i++) await _file(tester, '$i.png', [..._png, i]),
    ]);
    final ids = [for (final x in v.get(a.id)!.attachments) x.id];
    openGalleryScreen(_ctx(tester), a);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mediaOrder')));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('order_0'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(tester.getCenter(find.byKey(const Key('order_2'))));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    await pumpIo(tester);
    expect(
      [for (final x in v.get(a.id)!.attachments) x.id],
      [ids[1], ids[2], ids[0]],
    );
  });
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
