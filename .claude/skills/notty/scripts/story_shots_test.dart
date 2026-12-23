// Screenshots of a story: the note, reading in each way, writing. Run:
//   cp .claude/skills/notty/scripts/story_shots_test.dart test/zz_story.dart
//   NOTTY_SHOTS=dir flutter test test/zz_story.dart; rm test/zz_story.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/story/reader_look.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/story_add.dart';
import 'package:notty/ui/story/writer_screen.dart';

import 'fakes.dart';

final out = Platform.environment['NOTTY_SHOTS'] ?? '/tmp/notty-shots';
const fonts = '/opt/sdk/flutter/bin/cache/artifacts/material_fonts';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    final b = File('$fonts/$f').readAsBytesSync();
    l.addFont(Future.value(ByteData.view(b.buffer)));
  }
  await l.load();
}

var _n = 0;
Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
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

Future<void> scroll(WidgetTester tester, double dy) async {
  final list = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  if (list.evaluate().isEmpty) return;
  await tester.drag(list.first, Offset(0, -dy));
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

const text =
    'Дождь начался ещё до рассвета, и к полудню весь квартал пах мокрым деревом и остывшим чаем. Она стояла у ворот и не решалась постучать.\n'
    '— Ты всё-таки пришла, — сказал он, *не оборачиваясь*.\n'
    '— Я обещала.\n'
    'Он кивнул. За его спиной, на старой стойке, лежал клинок — тот самый, о котором рассказывала [[Рукия]]. Лезвие было чистым, будто им никогда не пользовались, и всё же в комнате стало холоднее.\n'
    '**Не трогай его.** Ещё рано.\n'
    '***\n'
    'К вечеру дождь стих. Город медленно возвращался к жизни: открывались лавки, загорались фонари, кто-то смеялся на соседней улице, и этот смех казался ей чужим и очень далёким.\n';

void main() {
  setUpAll(() async {
    await _font('Roboto', [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
    ]);
    await _font('MaterialIcons', ['MaterialIcons-Regular.otf']);
    for (final f in readerFonts) {
      await _font(f.$2, [
        'Roboto-Regular.ttf',
        'Roboto-Bold.ttf',
        'Roboto-Italic.ttf',
      ]);
    }
  });

  testWidgets('story', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Клинок под дождём',
        template: 'story',
      );
      n.data['status'] = 'Пишу';
      n.data['genres'] = ['Драма', 'Мистика'];
      n.text = 'История о девушке, которая вернулась за чужим мечом.';
      final a = await app.vault.addFileAttachment(
        n,
        await writeImage(
          '${services.root.path}/p.bmp',
          0x557799,
          width: 160,
          height: 90,
        ),
        kind: AttachmentKind.image,
      );
      addParts(n, [
        const FoundPart('Возвращение', '', volume: 'Том 1. Дождь'),
        FoundPart('Чужой меч', text * 6),
        FoundPart('', text * 3),
        FoundPart('Тишина', text * 2, volume: 'Том 2. Снег'),
        const FoundPart('Последний фонарь', ''),
      ], DateTime(2026, 12, 23, 14, 5));
      final p = storyParts(n);
      p[0].write([
        Block(text: text),
        Block(
          kind: BlockKind.image,
          ref: a.id,
          width: 0.8,
          text: 'Старый квартал',
        ),
        Block(text: text * 4),
      ], DateTime(2026, 12, 22, 9, 30));
      p[2]
        ..goal = 900
        ..draft = 'он узнаёт её по голосу';
      n.sections = p;
      setRead(n, p[0].id, true);
      setPlace(n, Place(p[1].id, 2));
      setMarks(n, [
        StoryMark(
          part: p[0].id,
          index: 1,
          quote: 'Ты всё-таки пришла',
          color: markColors[0],
          note: 'первая фраза',
          at: DateTime(2026),
        ),
        StoryMark(
          part: p[0].id,
          index: 0,
          quote: 'Дождь начался',
          at: DateTime(2026),
        ),
      ]);
      await app.vault.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    BuildContext ctx() => tester.element(find.byType(Scaffold).last);
    Future<void> settle() async {
      await pumpIo(tester);
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    Future<void> middle() async {
      await tester.tapAt(const Offset(200, 430));
      await tester.pumpAndSettle();
    }

    Future<void> look(ReaderLook l) => io(
      tester,
      () => app.updateSettings(app.vault.settings.copyWith(reader: l.toJson())),
    );

    unawaited(openNode(ctx(), n));
    await settle();
    await shot(tester, 'note');
    await scroll(tester, 500);
    await shot(tester, 'note_down');

    final first = storyParts(n).first.id;
    unawaited(openReader(ctx(), n, at: Place(first, -1)));
    await settle();
    await shot(tester, 'read');
    await middle();
    await shot(tester, 'read_bars');
    await tester.tap(find.byKey(const Key('readerToc')));
    await tester.pumpAndSettle();
    await shot(tester, 'contents');
    await tester.tap(find.text('Закладки'));
    await tester.pumpAndSettle();
    await shot(tester, 'marks');
    await tester.tapAt(const Offset(390, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('readerLook')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('paper_1')));
    await tester.pumpAndSettle();
    await shot(tester, 'look');
    await tester.tapAt(const Offset(200, 60));
    await tester.pumpAndSettle();
    await tester.longPressAt(const Offset(150, 150));
    await tester.pumpAndSettle();
    await shot(tester, 'hold');
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    for (var i = 0; i < 9; i++) {
      await tester.drag(
        find.byKey(const Key('readerText')),
        const Offset(0, -700),
      );
      await tester.pumpAndSettle();
    }
    await shot(tester, 'part_end');
    await back(tester);
    await settle();

    await look(
      const ReaderLook(mode: ReadMode.pages, paper: 3, font: 1, justify: true),
    );
    unawaited(openReader(ctx(), n, at: Place(first, -1)));
    await settle();
    await shot(tester, 'pages');
    await tester.tapAt(const Offset(380, 430));
    await settle();
    await shot(tester, 'pages_2');
    await back(tester);
    await settle();

    await look(const ReaderLook());
    unawaited(openWriter(ctx(), n, Place(first, 3)));
    await settle();
    await shot(tester, 'write');
    await tester.tap(find.byKey(const Key('writerMenu')));
    await tester.pumpAndSettle();
    await shot(tester, 'write_menu');
    await tester.tapAt(const Offset(20, 800));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const Key('strip_1')));
    await tester.pumpAndSettle();
    await shot(tester, 'write_part');
    await back(tester);
    await back(tester);
    await settle();

    unawaited(addStory(ctx(), null));
    await settle();
    await shot(tester, 'new');
    services.clipboard = 'Глава 1\n\n$text\n\nГлава 2\n\n$text';
    await tester.tap(find.byKey(const Key('putPaste')));
    await settle();
    await shot(tester, 'new_found');
    await tester.tap(find.byKey(const Key('foundCut')));
    await settle();
    await shot(tester, 'new_cut');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await settle();
    services
      ..clipboard = 'Глава 3\n\n${text * 2}'
      ..clipboardAt = DateTime.now();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    await settle();
    await shot(tester, 'new_clip');
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(seconds: 2));
    }
  });
}
