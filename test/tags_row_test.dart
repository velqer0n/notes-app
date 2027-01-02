import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/smart_translator.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/parts_screen.dart';

import 'fakes.dart';

void main() {
  testWidgets('tags of a note: small, a line or two; changed by the pencil', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(
      t,
      () => v.createNode(NodeType.note, null, title: 'Кит'),
    );
    n.data['template'] = 'title';
    n.data['kind'] = 'Манга';
    n.tags = ['школа', 'азартные игры', 'психология', 'дружба', 'шантаж'];
    setChapters(n, [
      for (var i = 1; i < 4; i++) Chapter(id: '$i', att: 'a$i', number: '$i'),
    ]);
    setMangaPlace(n, (chapter: '3', page: 0, into: 0));
    await io(t, () => v.save(n));
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    final first = t.getRect(find.byKey(const Key('tag_школа')));
    final last = t.getRect(find.byKey(const Key('tag_шантаж')));
    expect(last.bottom - first.top, lessThan(70));
    // Nobody has begun it: from the first one, not the one looked into.
    expect(find.text('Читать: Глава 1'), findsOneWidget);
    await t.tap(find.byKey(const Key('tagsEdit')));
    await t.pumpAndSettle();
    expect(find.text('Теги'), findsWidgets);
  });

  testWidgets('a translator too heavy for the phone is said to be so', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    final memory = readMemory;
    addTearDown(() => readMemory = memory);
    readMemory = () => (all: (5.5 * (1 << 30)).round(), free: 3 << 30);
    final (app, s) = await startApp(t);
    s.smart = FakeSmart();
    await setupVault(t);
    await io(t, () async {
      final d = Directory('${(await s.appDir()).path}/parts/smart_small');
      await d.create(recursive: true);
      final f = await File('${d.path}/smart.gguf').open(mode: FileMode.write);
      // ignore: invalid_use_of_protected_member
      await f.truncate(SmartPart.small.files.single.size);
      await f.close();
    });
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(builder: (_) => const PartsScreen()),
      ),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('partsGroup_translate')));
    await t.pumpAndSettle();
    // Only the one of Yandex; the former big one is not offered.
    expect(find.textContaining('Тяжёл для этого телефона'), findsOneWidget);
    expect(find.byKey(const Key('part_smart')), findsNothing);
    await t.tap(find.byKey(const Key('part_smart_small')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('partUse_smart_small')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('partUse_smart_small')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(app.settings.views['translator'], 'small');
    expect(find.text('Переводит сейчас'), findsOneWidget);
  });
}
