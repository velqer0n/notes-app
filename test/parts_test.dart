import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/services/drawn_net.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/ui/parts.dart';
import 'package:notty/ui/widgets/attachments_view.dart' show formatSize;
import 'package:notty/ui/screens/parts_screen.dart';

import 'fakes.dart';

void main() {
  final text = ExtraPart.text.files, cut = ExtraPart.cut.files;
  testWidgets('words off a photo: the part is offered first', (tester) async {
    final (_, services) = await startApp(tester);
    ExtraPart.text.files = text;
    await setupVault(tester);
    final c = tester.element(find.byType(Scaffold).first);
    bool? got;
    unawaited(partReady(c, ExtraPart.text).then((x) => got = x));
    await pumpUntil(tester, find.text('СКАЧАТЬ'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(formatSize(ExtraPart.text.size)),
      findsOneWidget,
    );
    Navigator.pop(tester.element(find.text('СКАЧАТЬ')), false);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(got, isFalse);
    expect(services.ocrFiles, isEmpty);
  });

  test('nothing heavy is carried in the app', () {
    final y = File('pubspec.yaml').readAsStringSync();
    expect(y, isNot(contains('assets/cut/')));
    expect(y, isNot(contains('assets/tessdata/')));
    // The files the app asks for are those kept in the repository.
    for (final p in [ExtraPart.cut, ExtraPart.text]) {
      for (final f in p.files) {
        expect(File('models/${p.id}/${f.name}').lengthSync(), f.size);
      }
    }
    expect(
      DrawnStore.sizeOf(fine: true),
      greaterThan(DrawnStore.sizeOf(fine: false)),
    );
  });

  testWidgets('a part here is shown and can be removed', (tester) async {
    final part = ExtraPart.text;
    final (_, services) = await startApp(tester);
    part.files = text;
    ExtraPart.cut.files = cut;
    await setupVault(tester);
    await io(tester, () async {
      await part.look(services);
      await part.dir!.create(recursive: true);
      for (final f in part.files) {
        final r = await File('${part.dir!.path}/${f.name}')
            .open(mode: FileMode.write);
        await r.truncate(f.size);
        await r.close();
      }
    });
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const PartsScreen()));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('partDrop_tessdata')), findsOneWidget);
    expect(find.byKey(const Key('partGet_cut')), findsOneWidget);
    // The list is longer than the screen.
    await tester.scrollUntilVisible(
      find.byKey(const Key('partGet_whoFine')),
      200,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('partDrop_tessdata')),
      -200,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partDrop_tessdata')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('УДАЛИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('partGet_tessdata')), findsOneWidget);
    expect(await io(tester, () => part.dir!.exists()), isFalse);
  });

  testWidgets('the light translator: each way, and what is left to get', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (_, services) = await startApp(t);
    await setupVault(t);
    late Directory dir;
    await io(t, () async {
      dir = Directory('${(await services.appDir()).path}/parts/light');
      await dir.create(recursive: true);
      for (final w in ['en-ru', 'ja-en']) {
        for (final f in lightFiles[w]!) {
          await File('${dir.path}/${lightBare(f)}').writeAsString('x');
        }
      }
    });
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(builder: (_) => const PartsScreen()),
      ),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    Future<void> to(Finder f) async {
      await t.scrollUntilVisible(
        f,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await t.pumpAndSettle();
    }

    await to(find.byKey(const Key('part_light')));
    await t.tap(find.byKey(const Key('part_light')));
    await t.pumpAndSettle();
    String size(String w) =>
        formatSize(lightFiles[w]!.fold(0, (a, f) => a + f.size));
    await to(find.byKey(const Key('part_light_zh-ru')));
    expect(find.text('Китайский → русский'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('part_light_zh-ru')),
        matching: find.text('Докачать ${size('zh-en')} · через английский'),
      ),
      findsOneWidget,
    );
    // Taking Japanese away leaves what the others need.
    await to(find.byKey(const Key('partDrop_light_ja-ru')));
    await t.tap(find.byKey(const Key('partDrop_light_ja-ru')));
    await t.pumpAndSettle();
    await t.tap(find.text('УДАЛИТЬ'));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(
      File('${dir.path}/${lightBare(lightFiles['en-ru']!.first)}').existsSync(),
      isTrue,
    );
    expect(
      File('${dir.path}/${lightBare(lightFiles['ja-en']!.first)}').existsSync(),
      isFalse,
    );
    expect(find.byKey(const Key('partGet_light_ja-ru')), findsOneWidget);
    expect(find.byKey(const Key('partDrop_light_en-ru')), findsOneWidget);
  });
}
