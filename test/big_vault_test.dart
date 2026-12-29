import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/core/image_size.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/small_pictures.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/slow_log.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Thousands of notes in folders, some with links to one another.
List<Node> many(int count) => [
  for (var i = 0; i < 200; i++)
    Node(
      id: 'f$i',
      type: NodeType.folder,
      title: 'Папка $i',
      parentId: i < 20 ? null : 'f${i ~/ 6}',
    ),
  for (var i = 0; i < count; i++)
    Node(
      id: 'n$i',
      type: NodeType.note,
      title: 'Запись $i',
      parentId: 'f${i % 200}',
      updatedAt: DateTime(2026).add(Duration(minutes: i * 7919 % count)),
      data: {
        'text':
            '${'Слова этой записи. ' * 40}'
            '${i % 50 == 1 ? '[[Запись ${i - 1}]]' : ''}',
      },
    ),
];

/// A photo that does not pack well, as those of a camera.
Uint8List photo(int w, int h, {bool clear = false}) {
  final m = img.Image(width: w, height: h, numChannels: clear ? 4 : 3);
  var r = 7;
  for (final p in m) {
    r = (r * 1103515245 + 12345) & 0x7fffffff;
    p.setRgba(r & 255, (r >> 8) & 255, (r >> 16) & 255, clear ? 120 : 255);
  }
  return clear ? img.encodePng(m) : img.encodeJpg(m, quality: 92);
}

int best(void Function() f) {
  var out = 1 << 30;
  for (var i = 0; i < 5; i++) {
    final sw = Stopwatch()..start();
    f();
    if (sw.elapsedMilliseconds < out) out = sw.elapsedMilliseconds;
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('5000 notes: a save does not read all of them anew', () async {
    final (_, v) = await newVault();
    v.insertNodes(many(5000)).ignore();
    expect([for (final n in v.backlinks('n0')) n.id], ['n1']);
    final n = v.get('n7')!;
    // Everything anew against one note anew: the machine's own speed does
    // not matter.
    final all = best(() {
      v.notifyListeners();
      v.backlinks('n0');
    });
    final one = best(() {
      v.save(n).ignore();
      v.backlinks('n0');
    });
    expect(one, lessThan(all * 0.7), reason: 'one $one ms, all $all ms');
    expect(best(() => v.allNotes()), lessThan(200));
    expect(best(() => v.notesUnder(null)), lessThan(300));
  });

  test('links and search follow a note that was changed', () async {
    final (_, v) = await newVault();
    v.insertNodes(many(60)).ignore();
    expect([for (final n in v.backlinks('n0')) n.id], ['n1']);
    expect(v.search('единорог'), isEmpty);
    final n = v.get('n3')!..data['text'] = 'единорог и [[Запись 0]]';
    await v.save(n);
    expect({for (final n in v.backlinks('n0')) n.id}, {'n1', 'n3'});
    expect([for (final n in v.search('единорог')) n.id], ['n3']);
    await v.rename('n0', 'Другое имя');
    expect(v.backlinks('n0'), isEmpty);
    expect([for (final n in v.search('другое имя')) n.id], ['n0']);
    await v.addRelation(v.get('n5')!, 'custom', v.get('n6')!, label: 'друг');
    expect(v.relationsOf(v.get('n6')!).single.other.id, 'n5');
    await v.trash('n3');
    expect(v.search('единорог'), isEmpty);
  });

  test('pictures are kept by their weight', () {
    final c = WeighedCache(1000);
    for (var i = 0; i < 10; i++) {
      c['$i'] = Uint8List(200);
    }
    expect(c.weight, 1000);
    expect(c['4'], isNull);
    expect(c['5'], isNotNull); // used: the last to go now
    c['x'] = Uint8List(200);
    expect(c['5'], isNotNull);
    expect(c['6'], isNull);
    c['huge'] = Uint8List(600);
    expect(c['huge'], isNull);
    c['x'] = Uint8List(100);
    expect(c.weight, 900);
  });

  group('small copies', () {
    Future<(Vault, String)> withPhoto(Uint8List b) async {
      final (store, v) = await newVault();
      final f = File('${(await tempDir()).path}/p')..writeAsBytesSync(b);
      await store.filesDir.create(recursive: true);
      await store.importAttachment(v.cipher, f, 'p');
      return (v, 'p');
    }

    test('of a heavy photo, kept and made anew after an edit', () async {
      final b = photo(1600, 1200);
      expect(b.length, greaterThan(SmallPictures.light));
      final (v, id) = await withPhoto(b);
      final s = await SmallPictures.of(v).read(id);
      expect(s.small, (640, 480));
      expect(imageSize(s.bytes), (640, 480));
      expect(s.bytes.length, lessThan(b.length));
      expect(v.hasSmall(id), isTrue);
      // Sealed as everything else.
      expect(imageSize(v.store.smallFile(id).readAsBytesSync()), isNull);
      // The photo itself is as it was.
      expect(await v.readAttachment(id), b);
      v.freeMemory();
      expect(await v.readSmall(id), s.bytes);

      final other = File('${(await tempDir()).path}/o')
        ..writeAsBytesSync(photo(1000, 1500));
      await v.store.importAttachment(v.cipher, other, id);
      v.freeMemory();
      expect(await v.readSmall(id), isNull);
      expect((await SmallPictures.of(v).read(id)).small, (480, 720));
      await v.store.deleteAttachment(id);
      expect(v.hasSmall(id), isFalse);
    });

    test('a see-through one stays so, a light one is itself', () async {
      final (v, id) = await withPhoto(photo(900, 900, clear: true));
      final s = await SmallPictures.of(v).read(id);
      expect(s.small, (480, 480));
      expect(img.decodeImage(s.bytes)!.getPixel(5, 5).a, lessThan(255));

      final light = photo(120, 90);
      final (w, i) = await withPhoto(light);
      final l = await SmallPictures.of(w).read(i);
      expect(l.small, isNull);
      expect(l.bytes, light);
      expect(w.hasSmall(i), isFalse);
    });

    test('made ahead only while it is quiet', () async {
      final (v, id) = await withPhoto(photo(1600, 1200));
      var asked = 0;
      Future<int> fill(bool stop) => SmallPictures.of(
        v,
      ).fill([id, id, 'none'], quiet: () async => asked++, stopped: () => stop);
      expect(await fill(true), 0);
      expect(await fill(false), 1);
      expect(asked, 1);
    });
  });

  testWidgets('a tile shows the small copy, a big place the photo itself', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await t.runAsync(() async {
      final f = File('${(await tempDir()).path}/p')
        ..writeAsBytesSync(photo(1600, 1200));
      await v.store.filesDir.create(recursive: true);
      await v.store.importAttachment(v.cipher, f, 'p');
    });
    int shown() => switch (t.widget<Image>(find.byType(Image)).image) {
      final ResizeImage r => imageSize(
        (r.imageProvider as MemoryImage).bytes,
      )!.$1,
      final MemoryImage m => imageSize(m.bytes)!.$1,
      _ => 0,
    };
    Future<void> show(double side) async {
      await t.pumpWidget(
        AppScope(
          app: app,
          child: MaterialApp(
            home: Center(
              child: SizedBox.square(
                dimension: side,
                child: const EncryptedImage(attachmentId: 'p'),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(t, find.byType(Image));
    }

    final dpr = t.view.devicePixelRatio;
    await show(300 / dpr);
    expect(shown(), 640);
    // Changed by the editor while it is seen.
    v.changedFile = 'p';
    v.fileChanged.value++;
    await pumpIo(t);
    expect(t.takeException(), isNull);
    expect(shown(), 640);
    await show(1000 / dpr);
    for (var i = 0; i < 40 && shown() != 1600; i++) {
      await pumpIo(t);
    }
    expect(t.takeException(), isNull);
    expect(shown(), 1600);
    await t.pump(const Duration(seconds: 10));
  });

  test('what stumbled is counted by screens, a week long', () {
    final l = SlowLog.instance;
    l.count('Старый', [500], now: DateTime(2026, 1, 1));
    for (var d = 2; d < 9; d++) {
      l.count('Поиск', [16, 16, 40, 300], now: DateTime(2026, 1, d));
    }
    l.count('Плеер', [16, 60000], now: DateTime(2026, 1, 8));
    l.about['Запись'] = () => 'файлов 900';
    l.count('Запись', [4200, 300], now: DateTime(2026, 1, 8));
    l.about.clear();
    l.count('Запись', [200], now: DateTime(2026, 1, 8));
    final rows = {for (final (n, r) in l.rows()) n: r.toJson()};
    expect(rows, {
      'Поиск': [28, 14, 7, 300],
      'Плеер': [1, 0, 0, 0],
      'Запись': [3, 3, 3, 4200, 'файлов 900'],
    });
    final was = l.write();
    l.clear().ignore();
    expect(l.rows(), isEmpty);
    l.read(was);
    expect(l.write(), was);
    l.clear().ignore();
  });
}
