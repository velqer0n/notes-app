import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/photo_index.dart';
import 'package:notty/services/drawn_net.dart';
import 'package:notty/services/voice_store.dart' show VoiceFile;
import 'package:notty/ui/widgets/gallery_home.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Knows characters by the colour of the picture; a grey one is a
/// photograph.
class ColourNet implements DrawnNet {
  static int looked = 0;

  static List<double> _mean(Float32List x) {
    final n = x.length ~/ 3;
    return [
      for (var c = 0; c < 3; c++)
        x.sublist(c * n, (c + 1) * n).fold(0.0, (a, b) => a + b) / n,
    ];
  }

  @override
  Future<double> drawn(Float32List px) async {
    final m = _mean(px);
    return (m[0] - m[1]).abs() + (m[1] - m[2]).abs() < 0.05 ? 0.01 : 0.99;
  }

  @override
  Future<Float32List> heads(Float32List px, int w, int h) async =>
      Float32List.fromList([w / 2, h / 2, w * 0.7, h * 0.7, 0.9]);

  @override
  Future<Float32List> look(Float32List px) async {
    looked++;
    final m = _mean(px);
    final top = m.indexOf(m.reduce(math.max));
    final r = math.Random(top);
    return Float32List.fromList([
      for (var i = 0; i < 768; i++) r.nextDouble() - 0.5,
    ]);
  }

  @override
  Future<void> close() async {}
}

void main() {
  tearDown(() => DrawnStore.make = null);

  testWidgets('characters are found, named, gathered and searched by photo', (
    tester,
  ) async {
    DrawnStore.make = (_) => ColourNet();
    // Nothing to get: the networks are «here».
    final files = DrawnStore.files;
    DrawnStore.files = const <VoiceFile>[];
    addTearDown(() => DrawnStore.files = files);

    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node alya, shots;
    await io(tester, () async {
      Future<void> add(Node n, String name, int rgb, int h) async {
        final f = await writeImage(
          '${(await tempDir()).path}/$name.bmp',
          rgb,
          height: h,
        );
        await v.addFileAttachment(n, f, kind: AttachmentKind.image, name: name);
      }

      alya = await v.createNode(
        NodeType.note,
        null,
        title: 'Аля',
        template: 'character',
      );
      await add(alya, 'cover', 0xF05050, 64);
      alya.gallery = [alya.attachments.single.id];
      await v.save(alya);
      shots = await v.createNode(NodeType.note, null, title: 'Кадры');
      for (var i = 0; i < 3; i++) {
        await add(shots, 'red$i', 0xE04040 + i * 0x080000, 66 + i);
        await add(shots, 'blue$i', 0x4040E0 + i * 8, 66 + i);
      }
      await add(shots, 'human', 0x909090, 70);
    });
    String id(String name) =>
        shots.attachments.firstWhere((a) => a.name.startsWith(name)).id;

    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const GalleryHome()));
    await pumpIo(tester);
    await tester.tap(find.text('Альбомы'));
    await pumpUntil(tester, find.byKey(const Key('albumWho')));
    await tester.tap(find.byKey(const Key('albumWho')));
    await pumpUntil(tester, find.text('ПОСМОТРЕТЬ'));
    expect(find.text('Не просмотрено фото: 8'), findsOneWidget);
    await tester.tap(find.byKey(const Key('whoGo')));
    await pumpUntil(tester, find.text('Все фото просмотрены'));

    // Guesses are not made anew more often than this while it looks.
    await tester.pump(const Duration(seconds: 4));

    // A photograph is never compared by the face.
    final index = PhotoIndex.of(v);
    expect(index.seen[id('human')]!.drawn, isFalse);
    expect(index.seen[id('human')]!.faces, isEmpty);

    // Found by the cover of her note; one of them is not her.
    await pumpUntil(tester, find.byKey(const Key('whoMore_Аля')));
    await tester.tap(find.byKey(const Key('whoMore_Аля')));
    await pumpUntil(tester, find.byKey(Key('tick_${id('red2')}')));
    await tester.tap(find.byKey(Key('tick_${id('red2')}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tickDone')));
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(v.media.who[id('red0')], {alya.id});
    expect(v.media.who[id('red2')], isNull);
    expect(v.media.whoNot[id('red2')], {alya.id});
    final (left, _) = await io(tester, index.guesses);
    expect(left.where((g) => g.$2 == alya.id), isEmpty);

    // Three alike with no name get one.
    await pumpUntil(tester, find.text('НАЗВАТЬ'));
    await tester.tap(find.text('НАЗВАТЬ'));
    await pumpUntil(tester, find.byKey(const Key('tickDone')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('tickDone')));
    await pumpUntil(tester, find.byKey(const Key('whoQuery')));
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byKey(const Key('whoQuery')), 'Юки');
    await tester.pump();
    await tester.tap(find.byKey(const Key('whoNew')));
    await pumpUntil(tester, find.byKey(const Key('whoRow_Юки')));
    expect(find.text('3 фото'), findsWidgets);

    // An album of the two.
    await tester.tap(find.byKey(const Key('whoGather')));
    await pumpUntil(tester, find.byKey(const Key('gather_Аля')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('gather_Аля')));
    await tester.tap(find.byKey(const Key('gather_Юки')));
    await tester.pump();
    expect(find.text('СОБРАТЬ · 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gatherDone')));
    await pumpUntil(tester, find.textContaining('собирается сам'));
    final al = v.media.albums.single;
    expect(al.name, 'Аля или Юки');
    expect(v.albumMedia(al), hasLength(6));
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));

    // By a picture from outside: the character, and never a person.
    services.images.add(
      await io(
        tester,
        () async =>
            writeImage('${(await tempDir()).path}/q.bmp', 0xD03838, height: 60),
      ),
    );
    await tester.tap(find.byKey(const Key('whoSearch')));
    await pumpUntil(tester, find.byKey(const Key('searchGallery')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('searchGallery')));
    await pumpUntil(tester, find.byKey(const Key('searchWho_Аля')));
    expect(find.byKey(const Key('searchWho_Юки')), findsNothing);
    expect(
      find.textContaining('Персонажей на картинке: 1, узнал: Аля'),
      findsOneWidget,
    );

    // Another picture of her and one with nobody on it: what is like all.
    for (final (name, rgb) in [('q2', 0xE04848), ('nobody', 0x808080)]) {
      services.images.add(
        await io(
          tester,
          () async => writeImage(
            '${(await tempDir()).path}/$name.bmp',
            rgb,
            height: 60,
          ),
        ),
      );
    }
    services.pickMany = 2;
    await pumpUntil(tester, find.byKey(const Key('searchMore')));
    await tester.ensureVisible(find.byKey(const Key('searchMore')));
    await tester.tap(find.byKey(const Key('searchMore')));
    await pumpUntil(tester, find.text('Ищу персонажа по нескольким фото: 2'));
    expect(find.textContaining('без лица: 1'), findsOneWidget);
    await pumpUntil(tester, find.byKey(const Key('searchWho_Аля')));
    expect(find.byKey(const Key('searchWho_Юки')), findsNothing);
    services.pickMany = 1;
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));

    services.images.add(
      await io(
        tester,
        () async =>
            writeImage('${(await tempDir()).path}/h.bmp', 0x808080, height: 60),
      ),
    );
    ColourNet.looked = 0;
    await tester.tap(find.byKey(const Key('whoSearch')));
    await pumpUntil(tester, find.byKey(const Key('searchGallery')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('searchGallery')));
    await pumpUntil(tester, find.textContaining('людей по лицу не сличаю'));
    expect(ColourNet.looked, 0);

    // Kept for the next start, as it was.
    expect(File('${v.store.root.path}/photos.bin').existsSync(), isTrue);
    expect(index.task!.failed, isFalse);
    final before = index.seen;
    index.forget();
    await io(tester, index.load);
    expect(index.seen.keys, unorderedEquals(before.keys));
    final face = index.seen[id('red0')]!.faces.single;
    expect(face.$2, before[id('red0')]!.faces.single.$2);
    expect(index.left(faces: true), 0);
  });

  testWidgets('marks by hand on several photos at once', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node n;
    await io(tester, () async {
      n = await v.createNode(NodeType.note, null, title: 'Поездка');
      for (var i = 0; i < 3; i++) {
        final f = await writeImage(
          '${(await tempDir()).path}/p$i.bmp',
          0x808080 + i * 0x202020,
        );
        await v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: 'p$i',
        );
      }
    });
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const GalleryHome()));
    await pumpIo(tester);
    await tester.tap(find.text('Все').last);
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.longPress(find.byKey(Key('gridTile_${n.attachments[0].id}')));
    await tester.pump();
    await tester.tap(find.byKey(Key('gridTile_${n.attachments[1].id}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pickMore')));
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('pickWho')));
    await pumpUntil(tester, find.byKey(const Key('whoQuery')));
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byKey(const Key('whoQuery')), 'Брат');
    await tester.pump();
    await tester.tap(find.byKey(const Key('whoNew')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('whoDone')));
    await pumpIo(tester);
    final who = v.whoShown().keys.single;
    expect(v.whoName(who), 'Брат');
    expect(v.media.marked([who]), {n.attachments[0].id, n.attachments[1].id});
  });
}
