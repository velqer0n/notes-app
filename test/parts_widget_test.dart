import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/folder_pack_ui.dart';
import 'package:notty/ui/parts/join_flow.dart';
import 'package:notty/ui/parts/split_screen.dart';
import 'package:notty/ui/screens/place_screen.dart';
import 'package:notty/ui/share_in.dart';

import 'fakes.dart';
import 'helpers.dart' show tempDir;

const mb = 1 << 20;

Uint8List noise(int n, int seed) {
  final r = Random(seed);
  final b = Uint32List(n ~/ 4);
  for (var i = 0; i < b.length; i++) {
    b[i] = r.nextInt(1 << 32);
  }
  return b.buffer.asUint8List();
}

BuildContext top(WidgetTester t) => t.element(find.byType(Scaffold).last);

Future<void> tapKey(WidgetTester t, String k) async {
  final f = find.byKey(Key(k));
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
}

/// Lets real work run until [done].
Future<void> until(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await pumpIo(t, rounds: 3);
  }
  expect(
    done(),
    isTrue,
    reason: [
      for (final x in BackgroundWork.instance.tasks)
        '${x.title}: ${x.running ? 'идёт' : x.result}',
      for (final e in find.byType(Text).evaluate()) (e.widget as Text).data,
    ].join(' | '),
  );
}

/// Waits for real work, then lets the screen settle.
Future<void> seen(WidgetTester t, Finder f) async {
  await until(t, () => f.evaluate().isNotEmpty);
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> own(WidgetTester t, int n) async {
  await tapKey(t, 'splitOwn');
  await t.pump(const Duration(milliseconds: 400));
  await t.enterText(find.byType(TextField).last, '$n');
  await t.pump();
  await t.tap(find.text('ГОТОВО'));
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> idle(WidgetTester t) =>
    until(t, () => BackgroundWork.instance.tasks.every((x) => !x.running));

void main() {
  setUp(() => packIterations = 1000);

  testWidgets('any file: cut, sent with a note, put together to a byte', (
    t,
  ) async {
    final (_, services) = await startApp(t);
    await setupVault(t);
    final data = noise(3 * mb + 1000, 1);
    final f = (await io(
      t,
      () async =>
          File('${(await tempDir()).path}/игра.apk')..writeAsBytesSync(data),
    ));
    unawaited(splitFile(top(t), PickedFile(f, () async {})));
    await seen(t, find.byKey(const Key('splitWay_pieces')));
    // Nothing of an .apk may be taken apart by contents.
    expect(find.byKey(const Key('splitWay_size')), findsNothing);
    await own(t, 1);
    await seen(t, find.byKey(const Key('splitPart_0')));
    expect(find.text('4 части'), findsOneWidget);
    await tapKey(t, 'splitSendAll');
    await until(t, () => services.sharedFiles.length == 5);
    final sent = [...services.sharedFiles];
    expect(sent.last.path, endsWith('.txt'));

    // One is missing: said which, nothing made.
    services.pickedFiles = [sent[0], sent[2], sent[3], sent[4]];
    unawaited(joinPartsFlow(top(t)));
    await seen(t, find.textContaining('Не хватает'));

    services.pickedFiles = sent.reversed.toList();
    unawaited(joinPartsFlow(top(t)));
    await seen(t, find.byKey(const Key('madeSheet')));
    await tapKey(t, 'madeShare');
    await until(t, () => services.shared.isNotEmpty);
    expect(services.shared.single.path, endsWith('игра.apk'));
    expect(await io(t, services.shared.single.readAsBytes), data);
    await idle(t);
  });

  testWidgets('an archive by ticks: what is ticked goes apart', (t) async {
    final (_, services) = await startApp(t);
    await setupVault(t);
    final f = await io(t, () async {
      final f = File('${(await tempDir()).path}/набор.zip');
      final z = await ZipOut.create(f);
      for (var i = 0; i < 4; i++) {
        await z.addBytes('фото/$i.jpg', noise(1000, i));
      }
      await z.addBytes('видео/a.mp4', noise(2000, 9));
      await z.close();
      return f;
    });
    unawaited(splitFile(top(t), PickedFile(f, () async {})));
    await seen(t, find.byKey(const Key('splitWay_ticks')));
    await own(t, 100);
    await tapKey(t, 'splitWay_ticks');
    await seen(t, find.byKey(const Key('insideDone')));
    await tapKey(t, 'insideKind_photos');
    await tapKey(t, 'insideAll');
    await tapKey(t, 'insideDone');
    await t.pump(const Duration(milliseconds: 400));
    await seen(t, find.byKey(const Key('splitPart_1')));
    expect(find.text('Отмеченное'), findsOneWidget);
    await tapKey(t, 'splitShare_0');
    await until(t, () => services.shared.isNotEmpty);
    final z = await io(
      t,
      () async => PageZip.open(FileSource(services.shared.single)),
    );
    expect(z.entries.where((e) => !e.isDir).map((e) => e.name), [
      for (var i = 0; i < 4; i++) 'фото/$i.jpg',
    ]);
    await idle(t);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('splitDrop_0')), findsOneWidget);
  });

  testWidgets('a folder by kind, loaded part after part, back to its place', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (shelf, world, hero) = await io(t, () async {
      final shelf = await v.createNode(NodeType.folder, null, title: 'Полка');
      final world = await v.createNode(NodeType.folder, shelf.id, title: 'Мир');
      final hero = await v.createNode(NodeType.note, world.id, title: 'Герой');
      final dir = await tempDir();
      for (final (n, k) in [
        ('а.jpg', AttachmentKind.image),
        ('б.mp4', AttachmentKind.video),
      ]) {
        await v.addFileAttachment(
          hero,
          File('${dir.path}/$n')..writeAsBytesSync(noise(4000, k.index)),
          name: n,
          kind: k,
        );
      }
      return (shelf, world, hero);
    });
    final pack = await io(t, () async {
      final dir = await tempDir();
      final f = File('${dir.path}/Мир.notty');
      await exportFolder(v, world, 'пароль', f, dir, iterations: 1000);
      return f;
    });
    unawaited(splitFile(top(t), PickedFile(pack, () async {})));
    await seen(t, find.text('ОТКРЫТЬ'));
    await t.enterText(find.byType(TextField).last, 'пароль');
    await t.pump();
    await t.tap(find.text('ОТКРЫТЬ'));
    await seen(t, find.byKey(const Key('splitWay_kinds')));
    await tapKey(t, 'splitWay_kinds');
    await own(t, 100);
    await seen(t, find.byKey(const Key('splitPart_2')));
    await tapKey(t, 'splitSendAll');
    await until(t, () => services.sharedFiles.length == 3);
    final parts = [...services.sharedFiles];
    await idle(t);
    await t.pump(const Duration(milliseconds: 400));
    Navigator.of(top(t)).pop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 400));

    await io(t, () async {
      await v.trash(world.id);
      await v.purge(world.id);
    });
    int loadings() => BackgroundWork.instance.tasks
        .where((x) => x.title == '«Мир» · из файла' && !x.running)
        .length;
    Future<void> load(int i, {bool ask = false}) async {
      BackgroundWork.instance.tasks.removeWhere((x) => !x.running);
      services.pickedFiles = [parts[i]];
      unawaited(importFolderFlow(top(t), null));
      await seen(t, find.text('ЗАГРУЗИТЬ'));
      await t.enterText(find.byType(TextField).last, 'пароль');
      await t.pump();
      await t.tap(find.text('ЗАГРУЗИТЬ'));
      if (ask) {
        await seen(t, find.byKey(const Key('packHome')));
        expect(find.text('Туда, где была: «Полка»'), findsOneWidget);
        await tapKey(t, 'packHome');
      }
      await t.pump(const Duration(milliseconds: 400));
      await until(t, () => loadings() == 1);
      await idle(t);
    }

    int whole(Vault v) => v
        .get(hero.id)!
        .attachments
        .where((a) => v.store.attachmentFile(a.id).existsSync())
        .length;
    await load(1, ask: true);
    expect(v.get(world.id)?.parentId, shelf.id);
    expect(whole(v), 1);

    // The space screen tells what is still to come.
    unawaited(
      Navigator.push<void>(
        top(t),
        MaterialPageRoute(builder: (_) => const PlaceScreen()),
      ),
    );
    await seen(t, find.byKey(Key('place_waiting_${world.id}')));
    Navigator.of(top(t)).pop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 400));

    await load(2);
    expect(whole(v), 2);
    expect(v.all.where((n) => n.title == 'Герой'), hasLength(1));
    expect(BackgroundWork.instance.tasks.any((x) => x.failed), isFalse);
  });

  testWidgets('shared parts: put together or kept as they are', (t) async {
    await startApp(t);
    await setupVault(t);
    final l = await io(t, () async {
      final d = await tempDir();
      return [
        for (var i = 1; i < 3; i++)
          File('${d.path}/книга.bin.00$i')..writeAsBytesSync(noise(400, i)),
      ];
    });
    unawaited(
      receiveShared(
        top(t),
        SharedData(
          files: [
            for (final f in l)
              SharedFile(
                f.path,
                f.uri.pathSegments.last,
                'application/octet-stream',
              ),
          ],
        ),
      ),
    );
    await seen(t, find.byKey(const Key('shareParts')));
    expect(find.byKey(const Key('sharePartsAsIs')), findsOneWidget);
    await tapKey(t, 'shareParts');
    await seen(t, find.byKey(const Key('madeSheet')));
    expect(find.textContaining('книга.bin'), findsWidgets);
    await idle(t);
  });
}
