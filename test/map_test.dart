import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/core/image_size.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/world_map.dart';
import 'package:notty/ui/navigation.dart' show openNode;
import 'package:notty/ui/widgets/world_map.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('picture sizes are read from the file header', () async {
    final dir = await tempDir();
    final bmp = await writeImage(
      '${dir.path}/a.bmp',
      0x123456,
      width: 30,
      height: 20,
    );
    expect(imageSize(await bmp.readAsBytes()), (30, 20));
    final png = Uint8List(32)
      ..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      ..setAll(16, [0, 0, 4, 0, 0, 0, 2, 0]);
    expect(imageSize(png), (1024, 512));
    final jpg = Uint8List(40)
      ..setAll(0, [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0, 0])
      ..setAll(8, [0xFF, 0xC0, 0x00, 0x11, 0x08, 0x01, 0xE0, 0x02, 0x80]);
    expect(imageSize(jpg), (640, 480));
    expect(imageSize(Uint8List(40)), isNull);
  });

  test('pins are stored and found from the linked note', () async {
    final (_, v) = await newVault();
    final map = await v.createNode(
      NodeType.note,
      null,
      title: 'Мир',
      template: 'map',
    );
    final town = await v.createNode(
      NodeType.note,
      null,
      title: 'Город',
      template: 'location',
    );
    map.pins = [
      MapPin(x: 0.2, y: 0.3, target: town.id),
      MapPin(x: 1.4, y: -1, label: 'Горы'),
    ];
    await v.save(map);
    final back = map.pins;
    expect(back[1].x, 1.0); // clamped
    expect(back[1].y, 0.0);
    expect(mapsShowing(v.all, town.id).single.$1.id, map.id);
    expect(pinTitle(back[0], town), 'Город');
    expect(pinTitle(back[1], null), 'Горы');
  });

  testWidgets('marks are put on the map and lead to notes', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (map, town) = await io(tester, () async {
      final map = await v.createNode(
        NodeType.note,
        null,
        title: 'Мир',
        template: 'map',
      );
      final town = await v.createNode(
        NodeType.note,
        null,
        title: 'Город',
        template: 'location',
      );
      final f = await writeImage(
        '${services.root.path}/m.bmp',
        0x335577,
        width: 60,
        height: 40,
      );
      final a = await v.addFileAttachment(map, f, kind: AttachmentKind.image);
      map.data['mapImage'] = a.id;
      map.data['mapRatio'] = 1.5;
      map.pins = [MapPin(x: 0.5, y: 0.5, target: town.id)];
      await v.save(map);
      return (map, town);
    });
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(openMap(ctx, map));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin_Город')), findsOneWidget);

    // ✎: a tap on an empty place adds a captioned mark.
    await tester.tap(find.byKey(const Key('mapEdit')));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byKey(const Key('mapCanvas')));
    await tester.tapAt(box.topLeft + Offset(box.width * 0.2, box.height * 0.8));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pinText')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Горы');
    await tester.tap(find.text('ДОБАВИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final pins = v.get(map.id)!.pins;
    expect(pins.map((p) => p.label), ['', 'Горы']);
    expect(pins.last.x, closeTo(0.2, 0.05));
    expect(pins.last.y, closeTo(0.8, 0.05));

    // Removing a mark.
    await tester.tap(find.byKey(const Key('pin_Горы')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pinDelete')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(map.id)!.pins, hasLength(1));

    // Out of ✎: a tap on a mark opens its note, which shows "На карте".
    await tester.tap(find.byKey(const Key('mapEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pin_Город')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(Key('onMap_${map.id}')), findsOneWidget);
    expect(town.title, 'Город');

    // The map note itself shows the picture.
    Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), map));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mapOpen')), findsOneWidget);
  });
}
