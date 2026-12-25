import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:notty/app_state.dart';
import 'package:notty/data/ink.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/pc_link.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/pdf/sign_parts.dart';
import 'package:notty/ui/pdf/sign_screen.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'fakes.dart';

/// Called after each step with its name: pictures of the screens are taken
/// here when needed.
Future<void> Function(WidgetTester t, String name) onStep = (_, _) async {};

Future<void> settle(WidgetTester t) async {
  await pumpIo(t, rounds: 20);
  await t.pump(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
}

Future<void> until(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await pumpIo(t, rounds: 10);
  }
  await settle(t);
}

void main() {
  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(Key(key)));
    await settle(t);
  }

  Future<Node> paper(WidgetTester t, (AppState, FakeServices) a) async {
    late Node n;
    await io(t, () async {
      final v = a.$1.vault;
      n = (await v.createNode(NodeType.note, null, title: 'Аренда'));
      await v.save(n);
      final font = pw.Font.ttf(
        File('assets/fonts/Roboto-Regular.ttf')
            .readAsBytesSync()
            .buffer
            .asByteData(),
      );
      final d = pw.Document();
      for (var i = 1; i < 3; i++) {
        d.addPage(
          pw.Page(
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'Договор, лист $i',
                  style: pw.TextStyle(font: font, fontSize: 26),
                ),
                pw.SizedBox(height: 20),
                for (var k = 0; k < 14; k++)
                  pw.Text(
                    'Пункт $k. Стороны договорились о том, что написано здесь.',
                    style: pw.TextStyle(font: font),
                  ),
                pw.Spacer(),
                pw.Text(
                  'Подпись ______________________',
                  style: pw.TextStyle(font: font, fontSize: 16),
                ),
              ],
            ),
          ),
        );
      }
      final f = File('${a.$2.root.path}/d.pdf')
        ..writeAsBytesSync(await d.save());
      await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.file,
        name: 'Договор.pdf',
      );
    });
    return n;
  }

  testWidgets('a paper is signed: drawn, moved, kept, saved beside', (t) async {
    final a = await startApp(t);
    await setupVault(t);
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.75;
    final n = await paper(t, a);
    final v = a.$1.vault;
    unawaited(
      signPaper(
        t.element(find.byType(Scaffold).first),
        n,
        n.attachments.single,
      ),
    );
    await pumpUntil(t, find.byKey(const Key('signDraw')));
    await settle(t);
    await onStep(t, 'kinds');
    await tap(t, 'signDraw');
    final pad = t.getRect(find.byKey(const Key('pad')));
    final g = await t.startGesture(pad.centerLeft + const Offset(60, 20));
    for (var i = 0; i < 60; i++) {
      await g.moveTo(
        pad.centerLeft + Offset(60 + i * 4, 20 + 40 * math.sin(i / 4) - i * .5),
        timeStamp: Duration(milliseconds: 12 * i),
      );
    }
    await g.up();
    await t.pump();
    await onStep(t, 'pad');
    await tap(t, 'padDone');
    await until(
      t,
      () =>
          t
              .widgetList<TextButton>(find.byKey(const Key('signSave')))
              .firstOrNull
              ?.onPressed !=
          null,
    );
    await onStep(t, 'placed');

    // Dragged up a bit; the page itself stays.
    final page = t.getRect(find.byKey(const Key('signPage')));
    final w = page.width - 24, h = w * 842 / 595;
    Offset at(double x, double y) =>
        page.center + Offset((x - .5) * w, (y - .5) * h);
    await t.dragFrom(at(.65, .78), const Offset(-40, 60));
    await settle(t);
    await onStep(t, 'moved');
    await tap(t, 'signSave');
    await settle(t);
    await onStep(t, 'saved');
    await until(t, () => n.attachments.length > 1);
    expect(n.attachments.map((x) => x.name), [
      'Договор.pdf',
      'Договор (подписан).pdf',
    ]);
    late int signs, pages;
    late String text;
    Offset? first, second;
    await io(t, () async {
      signs = (await loadSigns(v)).length;
      final d = await PdfDocument.openData(
        await v.readAttachment(n.attachments.last.id),
      );
      pages = d.pages.length;
      text = (await d.pages[0].loadText())!.fullText;
      // Blue ink where it was left, none at all on the other page.
      Future<Offset?> ink(int i) async {
        final im = (await d.pages[i].render(
          fullWidth: 595,
          fullHeight: 842,
          backgroundColor: 0xFFFFFFFF,
        ))!;
        var n = 0;
        var sum = Offset.zero;
        for (var k = 0; k < im.width * im.height; k++) {
          if (im.pixels[k * 4] - im.pixels[k * 4 + 2] < 60) continue;
          n++;
          sum += Offset((k % im.width).toDouble(), (k ~/ im.width).toDouble());
        }
        im.dispose();
        return n < 20 ? null : sum / n.toDouble();
      }

      first = await ink(0);
      second = await ink(1);
      await d.dispose();
    });
    expect((signs, pages), (1, 2));
    expect(text, contains('Договор'));
    expect(first!.dx, closeTo(595 * .65 - 40 * 595 / w, 25));
    expect(first!.dy, closeTo(842 * .78 + 60 * 595 / w, 25));
    expect(second, isNull);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('taken off a card, straightened, put onto a photo', (t) async {
    final a = await startApp(t);
    await setupVault(t);
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.75;
    final v = a.$1.vault;
    late Node n;
    await io(t, () async {
      // A card with waves, the signature climbing on it.
      final im = img.Image(width: 1200, height: 800);
      for (final p in im) {
        final wave = math.sin(p.x / 6 + 4 * math.sin(p.y / 30)) > .7;
        final l = 1 - .25 * p.x / 1200;
        p.setRgb(
          (wave ? 200 : 228) * l,
          (wave ? 222 : 236) * l,
          (wave ? 226 : 230) * l,
        );
      }
      for (var i = 0; i < 1600; i++) {
        final k = i / 1600;
        img.fillCircle(
          im,
          x: (400 + 420 * k + 30 * math.cos(k * 40)).round(),
          y: (470 - 90 * k + 50 * math.sin(k * 40) * (1 - k * .5)).round(),
          radius: 4,
          color: img.ColorRgb8(35, 45, 110),
        );
      }
      final card = File('${a.$2.root.path}/card.jpg')
        ..writeAsBytesSync(img.encodeJpg(im, quality: 88));
      a.$2.images.add(card);
      final sheet = img.Image(width: 900, height: 1200)
        ..clear(img.ColorRgb8(245, 244, 238));
      final f = File('${a.$2.root.path}/sheet.jpg')
        ..writeAsBytesSync(img.encodeJpg(sheet));
      n = (await v.createNode(NodeType.note, null, title: 'Справка'));
      await v.save(n);
      await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: 'Справка.jpg',
      );
    });
    unawaited(
      signPaper(
        t.element(find.byType(Scaffold).first),
        n,
        n.attachments.single,
      ),
    );
    await pumpUntil(t, find.byKey(const Key('signPhoto')));
    await settle(t);
    await tap(t, 'signPhoto');
    await onStep(t, 'from');
    await tap(t, 'signGallery');
    await onStep(t, 'crop');
    await tap(t, 'cropNext');
    await pumpUntil(t, find.byKey(const Key('signBoard')));
    await settle(t);
    await onStep(t, 'ink');
    // The right side of it is pulled down.
    final board = t.getRect(find.byKey(const Key('signBoard')));
    final w = board.width - 112, h = w * 240 / 720;
    for (final y in [-1, 1]) {
      await t.dragFrom(
        board.center + Offset(w / 2, h / 2 * y),
        const Offset(0, 40),
      );
      await t.pump();
    }
    await onStep(t, 'straight');
    await tap(t, 'signRub');
    await onStep(t, 'rub');
    await tap(t, 'signDone');
    await settle(t);
    await until(
      t,
      () =>
          t
              .widgetList<TextButton>(find.byKey(const Key('signSave')))
              .firstOrNull
              ?.onPressed !=
          null,
    );
    await onStep(t, 'onPhoto');
    late Ink kept;
    await io(t, () async => kept = (await loadSigns(v)).single.ink);
    // Lines only: the waves of the card are gone.
    final ink = kept.a.where((x) => x > 127).length / kept.a.length;
    expect(ink, inInclusiveRange(.03, .3));
    await tap(t, 'signSave');
    await settle(t);
    await until(t, () => n.attachments.length > 1);
    expect(n.attachments.last.name, 'Справка (подписан).jpg');
    expect(n.attachments.last.kind, AttachmentKind.image);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('a copy is marked, its words cannot be lifted off', (t) async {
    final a = await startApp(t);
    await setupVault(t);
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.75;
    final n = await paper(t, a);
    unawaited(
      markPaper(
        t.element(find.byType(Scaffold).first),
        n,
        n.attachments.single,
      ),
    );
    await pumpUntil(t, find.byKey(const Key('markSave')));
    await settle(t);
    await tap(t, 'markSave');
    expect(find.textContaining('для кого'), findsOneWidget);
    expect(n.attachments, hasLength(1));
    await t.enterText(
      find.byKey(const Key('markText')),
      'Копия только для банка',
    );
    await settle(t);
    await onStep(t, 'mark');
    await tap(t, 'markSave');
    await settle(t);
    await until(t, () => n.attachments.length > 1);
    expect(n.attachments.last.name, 'Договор (с пометкой).pdf');
    late int pages;
    late String text;
    await io(t, () async {
      final d = await PdfDocument.openData(
        await a.$1.vault.readAttachment(n.attachments.last.id),
      );
      pages = d.pages.length;
      text = (await d.pages[0].loadText())?.fullText ?? '';
      await d.dispose();
    });
    expect((pages, text), (2, ''));
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('a key: its date is read by the password, given to a PC', (
    t,
  ) async {
    PcLink.findAddress = () async => '127.0.0.1';
    final a = await startApp(t);
    await setupVault(t);
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.75;
    final v = a.$1.vault;
    late Node n;
    await io(t, () async {
      final keys =
          jsonDecode(File('test/data/keys.json').readAsStringSync()) as Map;
      final f = File('${a.$2.root.path}/k.p12')
        ..writeAsBytesSync(base64Decode(keys['rc2.p12'] as String));
      n = (await v.createNode(NodeType.note, null, title: 'Мой ключ'))
        ..data['template'] = 'ecp'
        ..data['password'] = 'wrong';
      await v.save(n);
      await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.file,
        name: 'AUTH_1.p12',
      );
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await settle(t);
    await tap(t, 'keyCheck');
    expect(find.text('Пароль не подошёл'), findsOneWidget);
    expect(n.data['expiry'], isNull);
    n.data['password'] = 'Qwerty12';
    await tap(t, 'keyCheck');
    await onStep(t, 'key');
    expect(find.textContaining('15.01.2027'), findsWidgets);
    expect(n.data['expiry'], '2027-01-15');
    expect(n.data['owner'], 'ТЕСТОВ ТЕСТ');
    expect(find.widgetWithText(TextField, 'ТЕСТОВ ТЕСТ'), findsOneWidget);
    await tap(t, 'keyGive_AUTH_1.p12');
    await onStep(t, 'give');
    await tap(t, 'keyToPc');
    await tap(t, 'pcStart');
    expect(PcLink.instance.outgoing.single.name, 'AUTH_1.p12');
    await onStep(t, 'pc');
    await io(t, () => PcLink.instance.stop());
    await t.pump(const Duration(seconds: 2));
  });
}
