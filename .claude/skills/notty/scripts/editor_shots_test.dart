// Screens of the photo editor, to look through after a change in it. NOT
// part of the suite: copy into test/ as zz_editor_test.dart, run with
//   NOTTY_PHOTO=<picture> NOTTY_LASSO="x,y x,y …" NOTTY_SHOTS=<dir>
// and remove again. The picture is any landscape photo; the outline is in
// parts of its sides.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/widgets/photo_gallery.dart';

import 'fakes.dart';

final out = Platform.environment['NOTTY_SHOTS'] ?? '/tmp/notty-shots';
const fonts = '/opt/sdk/flutter/bin/cache/artifacts/material_fonts';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(
      Future.value(ByteData.sublistView(File('$fonts/$f').readAsBytesSync())),
    );
  }
  await l.load();
}

var _n = 0;
Future<void> shot(WidgetTester tester, String name) async {
  await pumpIo(tester, rounds: 20);
  final ro = tester.binding.renderViews.first;
  final layer = ro.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final img = await layer.toImage(ro.paintBounds, pixelRatio: 1);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    _n++;
    File('$out/${_n.toString().padLeft(2, '0')}_$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('photo editor', (tester) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _font('Roboto', ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']);
      await _font('MaterialIcons', ['MaterialIcons-Regular.otf']);
    });
    await startApp(tester);
    await setupVault(tester);
    final ctx = tester.element(find.byType(Scaffold).first);
    final v = ctx.vault;
    final n = await io(tester, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Нимайя',
        template: 'character',
      );
      final a = await v.addFileAttachment(
        n,
        File(Platform.environment['NOTTY_PHOTO']!),
        kind: AttachmentKind.image,
        name: 'Фото 1',
      );
      n.gallery = [a.id];
      await v.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    await shot(tester, 'viewer');
    await tester.tap(find.byKey(const Key('viewerEdit')));
    await pumpUntil(tester, find.byKey(const Key('editorCanvas')));
    await pumpIo(tester);
    await shot(tester, 'crop');
    await tester.tap(find.byKey(const Key('ratio_square')));
    await shot(tester, 'square');
    await tester.tap(find.byKey(const Key('editorUndo')));

    Future<void> tool(String name) async {
      final f = find.byKey(Key('tool_$name'));
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tool('cut');
    await shot(tester, 'cut');
    // The picture fills the width with a margin of 8.
    final box = tester.getRect(find.byKey(const Key('editorCanvas')));
    final img = (await io(tester, () async {
      final b = await v.readAttachment(n.gallery.first);
      return (await (await ui.instantiateImageCodec(b)).getNextFrame()).image;
    }));
    final w = box.width - 16, h = w * img.height / img.width;
    final at = Rect.fromCenter(center: box.center, width: w, height: h);
    Offset p(double x, double y) =>
        Offset(at.left + x * at.width, at.top + y * at.height);
    final line = [
      for (final s in Platform.environment['NOTTY_LASSO']!.split(' '))
        p(double.parse(s.split(',')[0]), double.parse(s.split(',')[1])),
    ];
    final g = await tester.startGesture(line.first);
    for (var i = 1; i < line.length; i++) {
      for (var k = 1; k <= 4; k++) {
        await g.moveTo(Offset.lerp(line[i - 1], line[i], k / 4)!);
        await tester.pump();
      }
    }
    await shot(tester, 'lasso');
    await g.up();
    await pumpIo(tester, rounds: 200);
    await shot(tester, 'cut_done');
    await tester.tap(find.byKey(const Key('cut_erase')));
    await tester.pumpAndSettle();
    final e = await tester.startGesture(p(0.9, 0.85));
    await e.moveBy(const Offset(10, 5));
    await e.moveBy(const Offset(10, 5));
    await shot(tester, 'erase');
    await e.up();
    await tester.ensureVisible(find.byKey(const Key('back_blur')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('back_blur')));
    await shot(tester, 'blurred');

    await tool('filter');
    await shot(tester, 'filters');
    await tool('tone');
    await tester.tap(find.byKey(const Key('improve')));
    await shot(tester, 'tone');
    for (final t in ['hues', 'only', 'curves']) {
      await tester.ensureVisible(find.byKey(Key('toneTab_$t')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('toneTab_$t')));
      await shot(tester, t);
    }
    await tool('draw');
    await tester.tap(find.byKey(const Key('pen_arrow')));
    await tester.pumpAndSettle();
    await tester.dragFrom(p(0.1, 0.9), Offset(w * 0.25, -h * 0.35));
    await shot(tester, 'draw');
    await tool('text');
    await tester.tap(find.byKey(const Key('addText')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('layerText')), 'Нимайя!');
    await tester.tap(find.byKey(const Key('layerTextOk')));
    await tester.pumpAndSettle();
    await tester.dragFrom(box.center, Offset(-w * 0.2, h * 0.3));
    await shot(tester, 'text');
    await tool('sticker');
    await shot(tester, 'stickers');
    await tool('heal');
    await shot(tester, 'heal');
    await tool('spot');
    await tester.tapAt(p(0.5, 0.2));
    await shot(tester, 'spot');
    await tool('frame');
    await shot(tester, 'frame');
    await tester.tap(find.byKey(const Key('editorClose')));
    await shot(tester, 'leave');
    await tester.tap(find.byKey(const Key('leaveKeep')));
    await pumpIo(tester);
    await tester.tap(find.byKey(const Key('viewerEdit')));
    await pumpUntil(tester, find.byKey(const Key('editorCanvas')));
    await pumpIo(tester);
    await shot(tester, 'draft_back');
    await tester.tap(find.byKey(const Key('editorSave')));
    await shot(tester, 'save');
    await tester.tap(find.byKey(const Key('saveReplace')));
    await pumpIo(tester, rounds: 300);
    await shot(tester, 'after');
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester, rounds: 5);
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
