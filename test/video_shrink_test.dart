import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/mp4_info.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/files/apk_sheet.dart';
import 'package:notty/ui/files/guest_screen.dart';
import 'package:notty/ui/video_shrink.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';
import 'helpers.dart';

List<int> _u32(int x) =>
    (ByteData(4)..setUint32(0, x)).buffer.asUint8List().toList();
List<int> _box(String type, List<int> body) => [
  ..._u32(body.length + 8),
  ...type.codeUnits,
  ...body,
];

/// An mp4 with only the table in it, [pad] bytes of picture before it.
Uint8List _mp4({
  int w = 1920,
  int h = 1080,
  int seconds = 60,
  int fps = 30,
  bool turned = false,
  bool sound = true,
  int pad = 100,
}) {
  final zeros = List.filled(4, 0);
  List<int> trak(String kind, {bool video = false}) => _box('trak', [
    ..._box('tkhd', [
      ...List.filled(40, 0),
      ..._u32(turned ? 0 : 0x10000),
      ...List.filled(32, 0),
      ..._u32(video ? w << 16 : 0),
      ..._u32(video ? h << 16 : 0),
    ]),
    ..._box('mdia', [
      ..._box('mdhd', [
        ...List.filled(12, 0),
        ..._u32(1000),
        ..._u32(seconds * 1000),
        ...zeros,
      ]),
      ..._box('hdlr', [...zeros, ...zeros, ...kind.codeUnits, ...zeros]),
      ..._box('minf', [
        ..._box('stbl', [
          ..._box('stts', [
            ...zeros,
            ..._u32(1),
            ..._u32(seconds * fps),
            ..._u32(1000 ~/ fps),
          ]),
        ]),
      ]),
    ]),
  ]);
  return Uint8List.fromList([
    ..._box('ftyp', 'isom'.codeUnits),
    ..._box('mdat', List.filled(pad, 7)),
    ..._box('moov', [
      ..._box('mvhd', List.filled(100, 0)),
      if (sound) ...trak('soun'),
      ...trak('vide', video: true),
    ]),
  ]);
}

const _one = VideoInfo(width: 1920, height: 1080, us: 1000);
const _four = VideoInfo(width: 3840, height: 2160, us: 1000);

void main() {
  test('what a video is, read from the table inside it', () async {
    final d = await tempDir();
    Future<VideoInfo?> read(List<int> b) async {
      final f = File('${d.path}/v')..writeAsBytesSync(b);
      return readMp4(FileSource(f));
    }

    final i = (await read(_mp4()))!;
    expect(
      (i.width, i.height, i.us, i.fps, i.sound),
      (1920, 1080, 60000000, 30.0, true),
    );
    final t = (await read(_mp4(turned: true, sound: false)))!;
    expect((t.width, t.height, t.sound), (1080, 1920, false));
    final whole = _mp4();
    expect(await read(whole.sublist(0, whole.length - 40)), isNull);
    expect(await read(List.filled(500, 3)), isNull);
    expect(await read(const []), isNull);
  });

  test('a new video without its sound or its end is not taken', () {
    const was = VideoInfo(width: 10, height: 10, us: 60000000);
    expect(sameLength(was, was), isTrue);
    expect(sameLength(was, null), isFalse);
    expect(
      sameLength(was, const VideoInfo(width: 10, height: 10, us: 30000000)),
      isFalse,
    );
    expect(
      sameLength(
        was,
        const VideoInfo(width: 10, height: 10, us: 60000000, sound: false),
      ),
      isFalse,
    );
  });

  testWidgets('videos of the notes are made lighter, spoiled ones stay', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    s
      ..infos['was.mov'] = _four
      ..infos['was.mp4'] = _four
      ..infos['small.mp4'] = _one
      ..smallVideo = List.filled(9000, 1);
    final (n, a, b) = await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Поездка');
      final d = await tempDir();
      Future<Attachment> put(String name, int fill) async {
        final f = File('${d.path}/$name')
          ..writeAsBytesSync(List.filled(200000, fill));
        return v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.video,
          name: name,
        );
      }

      final a = await put('море.mov', 5);
      a.still = 1500;
      a.caption = 'волны';
      return (n, a, await put('горы.mp4', 6));
    });
    Future<void> run(Attachment x, {bool trash = false, int side = 1080}) => io(
      t,
      () async {
        await VideoShrinker.instance.start(v, s, [x], side: side, trash: trash);
      },
    );
    Attachment now(Attachment x) =>
        v.get(n.id)!.attachments.firstWhere((y) => y.id == x.id);
    await run(a);
    expect((now(a).size, now(a).name), (9000, 'море.mp4'));
    expect((now(a).still, now(a).caption), (1500, 'волны'));
    // A half of a video: the old one stays.
    s.infos['small.mp4'] = _long;
    await run(b);
    expect(now(b).size, 200000);
    expect(BackgroundWork.instance.tasks.last.failed, isTrue);
    // No room to open it.
    s
      ..infos['small.mp4'] = _one
      ..free = 1 << 20;
    await run(b);
    expect(now(b).size, 200000);
    expect(
      BackgroundWork.instance.tasks.last.result,
      contains('не хватило места'),
    );
    // Kept in the trash when asked.
    s.free = null;
    await run(b, trash: true);
    expect(now(b).size, 9000);
    expect(v.media.trash.single.attachment.size, 200000);
    BackgroundWork.instance.reset();
  });

  testWidgets('what each gives is seen first; the hopeless is not ticked', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (n, big, tiny) = await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Поездка');
      final d = await tempDir();
      Future<Attachment> put(String name, List<int> bytes) async {
        final f = File('${d.path}/$name')..writeAsBytesSync(bytes);
        return v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.video,
          name: name,
        );
      }

      return (
        n,
        // A second of 4K in 6 MB, a minute of 1080p in as much.
        await put('море.mp4', _mp4(w: 3840, h: 2160, seconds: 1, pad: 6000000)),
        await put('клип.mp4', _mp4(pad: 5000000)),
      );
    });
    s
      ..infos['was.mp4'] = _four
      ..infos['small.mp4'] = _one
      ..smallVideo = List.filled(9000, 1);
    unawaited(
      openShrink(t.element(find.byType(Scaffold).last), [(n, big), (n, tiny)]),
    );
    await pumpUntil(t, find.textContaining('2160p → 1080p'));
    await pumpUntil(t, find.textContaining('почти не уменьшится'));
    await pumpUntil(t, find.textContaining('Сжать 1 · '));
    await t.tap(find.byKey(const Key('shrinkGo')));
    for (var i = 0; i < 400 && VideoShrinker.instance.running; i++) {
      await pumpIo(t, rounds: 5);
    }
    expect(
      BackgroundWork.instance.tasks.last.result,
      startsWith('Сжато: 1, освобождено'),
    );
    final after = v.get(n.id)!.attachments;
    expect(after.firstWhere((x) => x.id == big.id).size, 9000);
    expect(after.firstWhere((x) => x.id == tiny.id).size, tiny.size);
    await t.pump(const Duration(seconds: 30));
    BackgroundWork.instance.reset();
  });

  test('an app: newer, older, a fake, not for this phone', () {
    ApkInfo of({
      int code = 5,
      int? had,
      bool same = true,
      bool fits = true,
      int min = 0,
    }) => ApkInfo(
      id: 'a',
      label: 'А',
      code: code,
      installed: had == null ? null : '1.$had',
      installedCode: had,
      sameSign: same,
      fits: fits,
      minSdk: min,
      sdk: 34,
    );
    expect(apkWords(of()), ('на телефоне нет', null));
    expect(apkWords(of(had: 4)), ('стоит 1.4 — это новее', null));
    expect(apkWords(of(had: 5)).$1, contains('уже стоит'));
    expect(apkWords(of(had: 6)).$2, contains('версия новее'));
    expect(apkWords(of(had: 4, same: false)).$2, contains('подделка'));
    expect(apkWords(of(fits: false)).$2, contains('процессора'));
    expect(apkWords(of(min: 35)).$2, contains('новый Android'));
  });

  testWidgets('an app is shown before it is installed; words are read here', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (n, a, log) = await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Файлы');
      final d = await tempDir();
      Future<Attachment> put(String name, List<int> bytes) async {
        final f = File('${d.path}/$name')..writeAsBytesSync(bytes);
        return v.addFileAttachment(n, f, kind: AttachmentKind.file, name: name);
      }

      return (
        n,
        await put('игра.apk', [1, 2, 3]),
        await put('server.log', 'строка журнала'.codeUnits),
      );
    });
    s.apk = const ApkInfo(
      id: 'x.game',
      label: 'Игра',
      version: '2.0',
      code: 2,
      installed: '1.0',
      installedCode: 1,
      asks: ['Доступ к камере'],
    );
    final context = t.element(find.byType(Scaffold).last);
    unawaited(openOther(context, a, node: n));
    await pumpUntil(t, find.byKey(const Key('apkInstall')));
    expect(find.text('Обновить'), findsOneWidget);
    expect(find.textContaining('стоит 1.0 — это новее'), findsOneWidget);
    expect(find.text('Что может просить: 1'), findsOneWidget);
    await t.tap(find.byKey(const Key('apkOpen')));
    await t.pumpAndSettle();
    await pumpIo(t);
    expect(s.apps, ['x.game']);
    unawaited(openOther(context, log, node: n));
    await pumpUntil(t, find.byType(GuestScreen));
    await t.pump(const Duration(seconds: 30));
  });
}

const _long = VideoInfo(width: 1920, height: 1080, us: 90000000);
