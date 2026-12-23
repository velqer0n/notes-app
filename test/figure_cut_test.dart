import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/editor/figure_cut.dart';
import 'package:notty/editor/photo_editor_screen.dart';
import 'package:notty/editor/smart_cut.dart';
import 'package:notty/ui/widgets/photo_gallery.dart';

import 'fakes.dart';
import 'photo_editor_test.dart' show openEditor, photos, settle;

/// Knows things by their colour: asked about a point, it shows the thing of
/// that colour; asked about a box, everything that is not the blue ground.
class ColourNet implements FigureNet {
  Float32List? px;
  int looks = 0, open = 0;

  int thing(int x, int y) {
    const n = 1024 * 1024;
    final i = (y * 4 + 2) * 1024 + x * 4 + 2;
    final r = px![i], g = px![n + i], b = px![2 * n + i];
    if (r > 1 && g < 0) return 1;
    if (g > 1 && r < 0) return 2;
    return b > 1 ? 0 : 3;
  }

  @override
  Future<Object> look(Float32List pixels) async {
    px = pixels;
    looks++;
    open++;
    return this;
  }

  @override
  Future<(Float32List, List<double>)> ask(
    Object seen,
    Float32List points,
    List<int> labels,
  ) async {
    final box = labels.contains(2);
    final at = thing(points[0] ~/ 4, points[1] ~/ 4);
    final m = Float32List(3 * 256 * 256)..fillRange(0, 3 * 256 * 256, -9);
    for (var y = 0; y < 256; y++) {
      for (var x = 0; x < 256; x++) {
        final t = thing(x, y);
        if (box ? t == 1 || t == 2 : t == at) m[y * 256 + x] = 9;
      }
    }
    return (m, [0.9, 0.1, 0.1]);
  }

  @override
  Future<void> forget(Object seen) async => open--;
  @override
  Future<void> close() async {}
}

class NoNet implements FigureNet {
  @override
  dynamic noSuchMethod(Invocation i) => throw StateError('no network here');
  @override
  Future<void> close() async {}
}

/// 400×300: a red figure in the middle, a green thing from its side to the
/// right edge, blue ground.
Uint8List scene() {
  final px = Uint8List(400 * 300 * 4);
  for (var y = 0; y < 300; y++) {
    for (var x = 0; x < 400; x++) {
      final c = x >= 120 && x < 220 && y >= 60 && y < 240
          ? const [230, 30, 30, 255]
          : x >= 220 && y >= 130 && y < 170
          ? const [30, 230, 30, 255]
          : const [30, 30, 230, 255];
      px.setAll((y * 400 + x) * 4, c);
    }
  }
  return px;
}

void main() {
  bool on(CutMask m, int x, int y) => m.a[y * m.w + x] > 127;

  test(
    'what reaches into the outline from outside is not the figure',
    () async {
      final net = ColourNet();
      final c = FigureCutter(net, scene(), 400, 300);
      final m = await c.outline(const [
        (0.25, 0.1),
        (0.65, 0.1),
        (0.65, 0.9),
        (0.25, 0.9),
      ]);
      expect(on(m, 170, 150), true);
      expect(on(m, 125, 65), true);
      expect(on(m, 215, 235), true);
      expect(on(m, 240, 150), false, reason: 'the green thing goes on outside');
      expect(on(m, 110, 150), false);

      // A tap brings the thing back whole, one more takes it away.
      final more = (await c.tap(0.6, 0.5, m))!;
      expect(on(more, 240, 150), true);
      expect(on(more, 170, 150), true);
      final less = (await c.tap(0.6, 0.5, more))!;
      expect(on(less, 240, 150), false);
      expect(on(less, 170, 150), true);
      // Not everything at once.
      expect(await c.tap(170 / 400, 0.5, less), null);
      expect(net.looks, 1, reason: 'the same place is looked at once');
      await c.close();
      expect(net.open, 0);
    },
  );

  testWidgets('outline, then a tap; without the network by colours', (
    tester,
  ) async {
    final old = PhotoEditorScreen.figureNet;
    addTearDown(() => PhotoEditorScreen.figureNet = old);
    final (_, n) = await photos(tester, 1);
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    PhotoEditorScreen.figureNet = NoNet.new;
    await openEditor(tester);
    await tester.tap(find.text('Вырезать'));
    await tester.pump();
    expect(find.textContaining('Обведите персонажа'), findsOneWidget);
    PhotoEditorScreenState state() =>
        tester.state(find.byType(PhotoEditorScreen));
    final box = tester.getRect(find.byKey(const Key('editorCanvas')));

    // From a point alone it is not clear what is meant.
    await tester.tapAt(box.center);
    await pumpIo(tester);
    expect(find.text('Сначала обведите персонажа пальцем'), findsOneWidget);
    expect(state().edit.mask, null);

    final g = await tester.startGesture(box.center - const Offset(60, 40));
    await g.moveBy(const Offset(kTouchSlop + 1, 0));
    for (final d in const [
      Offset(50, 0),
      Offset(50, 0),
      Offset(0, 80),
      Offset(-60, 0),
      Offset(-60, 0),
    ]) {
      await g.moveBy(d);
    }
    await g.up();
    for (var i = 0; i < 40 && state().edit.mask == null; i++) {
      await pumpIo(tester);
    }
    expect(state().edit.mask, isNotNull);
    expect(find.textContaining('лишнее уберётся'), findsOneWidget);

    final was = state().edit.mask;
    await tester.tapAt(box.center);
    await pumpIo(tester, rounds: 20);
    expect(find.textContaining('поправьте кистью'), findsOneWidget);
    expect(state().edit.mask, was);
    await settle(tester);
  });
}
