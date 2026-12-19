import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/similar_media.dart';

/// A left-to-right (or right-to-left) gradient picture of [w]×[h], as PNG.
Future<Uint8List> _picture(int w, int h, {bool flip = false}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  final colors = [Colors.black, Colors.white];
  c.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w.toDouble(), h / 3),
        flip ? colors.reversed.toList() : colors,
      ),
  );
  final img = await rec.endRecording().toImage(w, h);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

void main() {
  testWidgets('the same picture in two sizes is one group', (tester) async {
    final hashes = await tester.runAsync(() async {
      return [
        await pictureHash(await _picture(640, 360)),
        await pictureHash(await _picture(320, 180)),
        await pictureHash(await _picture(640, 360, flip: true)),
      ];
    });
    final (big, small, other) = (hashes![0]!, hashes[1]!, hashes[2]!);
    Node n(String id) => Node(id: id, type: NodeType.note, title: id);
    Attachment a(String id) =>
        Attachment(id: id, kind: AttachmentKind.image, name: id);
    final items = [
      (n('1'), a('big')),
      (n('2'), a('small')),
      (n('3'), a('other')),
    ];
    final g = similarGroups(items, {
      'big': big,
      'small': small,
      'other': other,
    });
    expect(g, hasLength(1));
    expect(g.single.map((it) => it.$2.id), ['big', 'small']);
  });

  test('videos of one size are one group; unknown pictures are left', () {
    Node n(String id) => Node(id: id, type: NodeType.note, title: id);
    Attachment v(String id, int size) =>
        Attachment(id: id, kind: AttachmentKind.video, name: id, size: size);
    final g = similarGroups([
      (n('1'), v('a', 100)),
      (n('2'), v('b', 100)),
      (n('3'), v('c', 200)),
    ], const {});
    expect(g.single.map((it) => it.$2.id), ['a', 'b']);
  });
}
