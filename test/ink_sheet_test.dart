import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/ink_sheet.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/ink/ink_screen.dart';
import 'package:notty/ui/ink/ink_paint.dart';

import 'fakes.dart';

void main() {
  test('a line is found by the rubber only where it passes', () {
    final l = InkLine(InkPen.pen, 0xFF000000, 4, [100, 300], [100, 100], [
      128,
      128,
    ]);
    expect(l.near(200, 105, 6), isTrue);
    expect(l.near(200, 130, 6), isFalse);
    expect(l.near(330, 100, 6), isFalse);
  });

  testWidgets('a sheet lives inside its picture', (tester) async {
    final s = InkSheet(
      paper: InkPaper.grid,
      back: 0xFFFFF8E1,
      height: 900,
      lines: [
        InkLine(InkPen.pen, 0xFFD32F2F, 5.5, [10, 700, 20], [5, 60, 800], [
          0,
          255,
          128,
        ]),
        InkLine(InkPen.marker, 0xFFFDD835, 40, [500], [400], [128]),
      ],
    );
    final png = (await tester.runAsync(() => inkPng(s)))!;
    final back = InkSheet.from(png)!;
    expect(back.paper, InkPaper.grid);
    expect(back.back, 0xFFFFF8E1);
    expect(back.lines.first.xs, [10, 700, 20]);
    expect(back.lines.first.ys, [5, 60, 800]);
    expect(back.lines.first.ps, [0, 255, 128]);
    expect(back.lines.last.pen, InkPen.marker);
    // Still a picture anybody opens.
    final img = (await tester.runAsync(() async {
      final c = await ui.instantiateImageCodec(png);
      return (await c.getNextFrame()).image;
    }))!;
    expect((img.width, img.height), (1440, 1296));
    // A picture that is no sheet.
    expect(InkSheet.from(png.sublist(0, 60)), isNull);
  });

  testWidgets('written, kept in a new note, written further', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final nav = tester.element(find.byType(Scaffold).first);
    Attachment? got;
    unawaited(openInk(nav).then((a) => got = a));
    await tester.pumpAndSettle();
    final area = find.byKey(const Key('inkSheet'));
    final at = tester.getTopLeft(area);
    Future<void> stroke(Offset from, Offset to) async {
      final g = await tester.startGesture(at + from);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(at + Offset.lerp(from, to, i / 10)!);
      }
      await g.up();
      await tester.pump();
    }

    InkScreenState state() => tester.state(find.byType(InkScreen));
    await stroke(const Offset(40, 60), const Offset(200, 60));
    await stroke(const Offset(40, 160), const Offset(200, 160));
    expect(state().sheet.lines, hasLength(2));

    // Two fingers move and stretch the sheet and draw nothing.
    final a = await tester.startGesture(at + const Offset(100, 200));
    final b = await tester.startGesture(at + const Offset(200, 200));
    await b.moveTo(at + const Offset(300, 200));
    await a.up();
    await b.up();
    await tester.pump();
    expect(state().sheet.lines, hasLength(2));

    // Rubbed out, and back.
    await tester.tap(find.byKey(const Key('inkUndo')));
    await tester.pump();
    expect(state().sheet.lines, hasLength(1));
    await tester.tap(find.byKey(const Key('inkRedo')));
    await tester.pump();
    expect(state().sheet.lines, hasLength(2));

    // Away and back: already kept, and once only.
    await io(tester, () => state().save());
    expect(v.all.where((n) => n.attachments.isNotEmpty), hasLength(1));
    await stroke(const Offset(60, 40), const Offset(60, 120));
    await tester.tap(find.byKey(const Key('inkDone')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final n = v.all.singleWhere((n) => n.attachments.isNotEmpty);
    expect(n.title, startsWith('От руки'));
    expect(n.attachments.single.id, got!.id);
    final sheet = InkSheet.from(
      await io(tester, () => v.readAttachment(got!.id)),
    )!;
    expect(sheet.lines, hasLength(3));

    // Nothing drawn: nothing made.
    final before = v.all.length;
    unawaited(openInk(nav));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('inkDone')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.all.length, before);
  });
}
