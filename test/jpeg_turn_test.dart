import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart' hide Image;
import 'package:notty/core/image_size.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/manga_reader.dart';

import 'fakes.dart';

/// A photo of a camera: [turn] is written into it, [more] bytes of other
/// things lie before the picture.
Uint8List camera(int turn, {int more = 0, bool little = true}) {
  final b = img.encodeJpg(img.Image(width: 64, height: 48));
  int lo(int v) => v & 0xFF;
  int hi(int v) => v >> 8;
  List<int> two(int v) => little ? [lo(v), hi(v)] : [hi(v), lo(v)];
  final four = little ? [1, 0, 0, 0] : [0, 0, 0, 1];
  final t = <int>[
    ...'Exif'.codeUnits, 0, 0, //
    ...(little ? 'II' : 'MM').codeUnits, ...two(42),
    ...(little ? [8, 0, 0, 0] : [0, 0, 0, 8]), ...two(1),
    ...two(0x112), ...two(3), ...four, ...two(turn), 0, 0,
    0, 0, 0, 0, ...List.filled(more, 0xFF),
  ];
  final n = t.length + 2;
  return Uint8List.fromList([
    0xFF, 0xD8, 0xFF, 0xE1, hi(n), lo(n), ...t, //
    ...b.skip(2),
  ]);
}

Future<Directory> dirFor() => Directory.systemTemp.createTemp('notty_jpeg');

void main() {
  testWidgets('a photo taken upright is measured as it is shown', (t) async {
    await t.runAsync(() async {
      for (final little in [true, false]) {
        for (final more in [0, 60000]) {
          for (var turn = 0; turn <= 8; turn++) {
            final b = camera(turn, more: more, little: little);
            final c = await ui.instantiateImageCodec(b);
            final i = (await c.getNextFrame()).image;
            expect(imageSize(b), (i.width, i.height), reason: '$turn $more');
            expect(imageSize(b), turn > 4 ? (48, 64) : (64, 48));
            expect(jpegTurn(b), turn == 0 ? 1 : turn);
          }
        }
      }
    });
    // Left-over bytes between the parts, as some sites send it.
    final b = img.encodeJpg(img.Image(width: 64, height: 48));
    final at = 4 + (b[4] << 8 | b[5]);
    final odd = Uint8List.fromList([
      ...b.take(at),
      ...[0x10, 0xFF, 0x00, 0x41, 0xFF, 0x20, 0x43],
      ...b.skip(at),
    ]);
    expect(imageSize(odd), (64, 48));
    expect(jpegTurn(Uint8List(3)), 1);
    expect(jpegTurn(img.encodePng(img.Image(width: 9, height: 9))), 1);
  });

  testWidgets('a chapter of such photos stands whole in the strip', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final n = await io(t, () async {
      final a = Archive();
      for (final (i, turn) in [1, 6, 8].indexed) {
        final b = camera(turn);
        a.addFile(ArchiveFile('$i.jpg', b.length, b));
      }
      final root = await dirFor();
      File('${root.path}/Кит 1.zip').writeAsBytesSync(ZipEncoder().encode(a));
      await takeIn(app.vault, (await scanFolder(root))!, null, await dirFor());
      final n = app.vault.allNotes().single;
      setChapters(n, [
        for (final c in chaptersOf(n))
          Chapter.fromJson({...c.toJson(), 'strip': true}),
      ]);
      await app.vault.save(n);
      return n;
    });
    final c = chaptersOf(n).single;
    unawaited(readManga(t.element(find.byType(Scaffold).last), n, c));
    for (var i = 0; i < 20; i++) {
      await pumpIo(t, rounds: 5);
      await t.pump(const Duration(milliseconds: 300));
    }
    Size of(int p) => t.getSize(find.byKey(Key('strip_${c.id}_${p}_0')));
    expect(of(0).aspectRatio, closeTo(64 / 48, 0.02));
    expect(of(1).aspectRatio, closeTo(48 / 64, 0.02));
    for (var i = 0; i < 6; i++) {
      await pumpIo(t, rounds: 10);
      await t.pump(const Duration(seconds: 3));
    }
  });
}
