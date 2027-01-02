import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/services/drawn_net.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/voice_store.dart' show VoiceFile;
import 'package:notty/ui/parts.dart';
import 'package:notty/ui/widgets/attachments_view.dart' show formatSize;
import 'package:notty/ui/screens/parts_screen.dart';

import 'fakes.dart';

/// Its downloads take as long as they are let to.
class _Slow extends FakeServices {
  _Slow(super.root);
  bool online = true;
  void Function(int, int)? tell;
  Completer<void> gate = Completer();
  @override
  Future<bool> reaches(String url) async => online;
  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    tell = onProgress;
    onProgress?.call(1 << 20, 3 << 20);
    while (!gate.isCompleted) {
      if (cancelled?.call() ?? false) throw StateError('cancelled');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await target.writeAsBytes([1, 2, 3]);
  }
}

void slowTests() {
  // [1, 2, 3].
  const sum =
      '039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81';
  Future<(BuildContext, _Slow, ExtraPart)> begin(WidgetTester t) async {
    final (_, s) = await startApp(t, make: _Slow.new);
    await setupVault(t);
    final part = ExtraPart('slow', 'Чтение', '', const [
      VoiceFile('a.bin', 'https://example.com/a.bin', 3, sum),
    ]);
    return (t.element(find.byType(Scaffold).first), s as _Slow, part);
  }

  Future<void> agree(WidgetTester t) async {
    await pumpUntil(t, find.text('СКАЧАТЬ'));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('СКАЧАТЬ'));
    await pumpUntil(t, find.byKey(const Key('partLoading')));
    await pumpIo(t);
  }

  testWidgets('a download shows how far it is and goes on by itself', (
    t,
  ) async {
    final (c, s, part) = await begin(t);
    bool? got;
    unawaited(partReady(c, part).then((x) => got = x));
    await agree(t);
    final line = t.widget<LinearProgressIndicator>(
      find.byKey(const Key('partShare')),
    );
    expect(line.value, isNotNull);
    expect(find.textContaining('1.0 из'), findsWidgets);
    expect(got, isNull);
    s.gate.complete();
    for (var i = 0; i < 20 && got == null; i++) {
      await pumpIo(t);
    }
    await t.pump(const Duration(seconds: 1));
    expect(got, isTrue);
    expect(find.byKey(const Key('partLoading')), findsNothing);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('hidden, it is got in the background and then goes on', (
    t,
  ) async {
    final (c, s, part) = await begin(t);
    bool? got;
    var later = 0;
    unawaited(partReady(c, part, later: () => later++).then((x) => got = x));
    await agree(t);
    await t.tap(find.byKey(const Key('partHide')));
    await pumpIo(t);
    expect(got, isFalse);
    expect(find.byKey(const Key('partLoading')), findsNothing);
    expect(part.loading, isTrue);
    expect(later, 0);
    s.gate.complete();
    for (var i = 0; i < 20 && later == 0; i++) {
      await pumpIo(t);
    }
    expect(later, 1);
    expect(part.ready, isTrue);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('stopped, it stops, and nothing goes on', (t) async {
    final (c, _, part) = await begin(t);
    bool? got;
    var later = 0;
    unawaited(partReady(c, part, later: () => later++).then((x) => got = x));
    await agree(t);
    await t.tap(find.byKey(const Key('partStop')));
    for (var i = 0; i < 20 && part.loading; i++) {
      await pumpIo(t);
    }
    expect((got, later, part.loading, part.ready), (false, 0, false, false));
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('without the internet it is said at once', (t) async {
    final (c, s, part) = await begin(t);
    s.online = false;
    bool? got;
    unawaited(partReady(c, part).then((x) => got = x));
    await pumpUntil(t, find.text('СКАЧАТЬ'));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('СКАЧАТЬ'));
    await pumpIo(t);
    expect(got, isFalse);
    expect(find.textContaining('Нет интернета'), findsOneWidget);
    expect(find.byKey(const Key('partLoading')), findsNothing);
    await t.pump(const Duration(seconds: 8));
  });
}

void main() {
  slowTests();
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
    // Shut, a group says how much of it is here.
    expect(find.textContaining('есть 1 из 5'), findsOneWidget);
    expect(find.byKey(const Key('partDrop_tessdata')), findsNothing);
    for (final g in ['photos', 'translate']) {
      await tester.ensureVisible(find.byKey(Key('partsGroup_$g')));
      await tester.tap(find.byKey(Key('partsGroup_$g')));
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      find.byKey(const Key('partDrop_tessdata')),
      200,
    );
    expect(find.byKey(const Key('partDrop_tessdata')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('partGet_comics')),
      -200,
    );
    // Only the languages that are ticked.
    await tester.ensureVisible(find.byKey(const Key('partGet_comics')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partGet_comics')));
    await tester.pumpAndSettle();
    String get() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('comicsPartsGet')),
            matching: find.byType(Text),
          ),
        )
        .data!;
    final ticks = find.byWidgetPredicate(
      (w) => w is CheckboxListTile && '${w.key}'.contains('comicsPart_'),
    );
    expect(ticks.evaluate().length, greaterThan(2));
    final whole = get();
    await tester.tap(ticks.at(2));
    await tester.pumpAndSettle();
    expect(get(), isNot(whole));
    for (var i = 0; i < ticks.evaluate().length; i++) {
      if (tester.widget<CheckboxListTile>(ticks.at(i)).value!) {
        await tester.tap(ticks.at(i));
        await tester.pumpAndSettle();
      }
    }
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('comicsPartsGet')))
          .onPressed,
      isNull,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('partGet_cut')), 100);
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
    // Only what is here.
    await tester.scrollUntilVisible(
      find.byKey(const Key('partsShow_here')),
      -200,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partsShow_here')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('partGet_cut')), findsNothing);
    expect(find.byKey(const Key('partsGroup_translate')), findsNothing);
    await tester.tap(find.byKey(const Key('partDrop_tessdata')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('УДАЛИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Пока ничего'), findsOneWidget);
    await tester.tap(find.byKey(const Key('partsShow_all')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('partGet_tessdata')),
      200,
    );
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

    if (find.byKey(const Key('part_light')).evaluate().isEmpty) {
      await t.tap(find.byKey(const Key('partsGroup_translate')));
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
    await pumpUntil(t, find.byKey(const Key('partGet_light_ja-ru')));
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
