import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/photo_look.dart';

import 'helpers.dart';

/// A made-up picture with a pattern of its own.
Pixels picture(int seed, {int w = 200, int h = 150}) {
  final r = math.Random(seed);
  final waves = [
    for (var i = 0; i < 6; i++)
      (r.nextDouble() * 0.09, r.nextDouble() * 0.09, r.nextDouble() * 6),
  ];
  final b = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var v = 0.0;
      for (final (a, c, p) in waves) {
        v += math.sin(x * a + y * c + p);
      }
      final g = (128 + v * 20).round().clamp(0, 255);
      final o = (y * w + x) * 4;
      b[o] = b[o + 1] = b[o + 2] = g;
      b[o + 3] = 255;
    }
  }
  return Pixels(b, w, h);
}

/// [p] with black strips over and under it, as in a screenshot.
Pixels framed(Pixels p, int strip) {
  final h = p.h + strip * 2;
  final b = Uint8List(p.w * h * 4);
  b.setRange(strip * p.w * 4, (strip + p.h) * p.w * 4, p.rgba);
  return Pixels(b, p.w, h);
}

Int8List look(int who, [int shift = 0]) {
  final r = math.Random(who), q = math.Random(who * 100 + shift);
  return Int8List.fromList([
    for (var i = 0; i < 768; i++)
      ((r.nextDouble() - 0.5) * 160 + (q.nextDouble() - 0.5) * 60).round(),
  ]);
}

void main() {
  test('a frame is found whole, cut and in a screenshot', () {
    final all = {for (var i = 1; i <= 12; i++) '$i': Grey.of(picture(i))};
    for (var i = 1; i <= 12; i++) {
      final p = picture(i);
      expect(findFrame(Grey.of(p), all).first.$1, '$i');
      final cut = Grey.of(p, box: const Box(40, 20, 170, 130));
      expect(findFrame(cut, all).first.$1, '$i', reason: 'cut $i');
      final shot = framed(p, 120);
      final inner = insideOf(shot);
      expect(inner.t, closeTo(120, 3));
      expect(findFrame(Grey.of(shot, box: inner), all).first.$1, '$i');
    }
    // One that is not there.
    expect(findFrame(Grey.of(picture(77)), all, sure: 0.95), isEmpty);
  });

  test('guesses: one name a photo, not the refused, not the marked', () {
    const at = Box(0, 0, 1, 1);
    final faces = [
      Face('a', at, look(1, 1)),
      Face('a', at, look(2, 1)),
      Face('b', at, look(1, 2)),
      Face('c', at, look(3, 1)),
    ];
    final known = {
      'Аля': [look(1)],
      'Юки': [look(2)],
    };
    List<String> names(List<(Face, String, double)> l) =>
        [for (final (f, w, _) in l) '${f.file}:$w']..sort();
    expect(names(guessWho(faces, known)), ['a:Аля', 'a:Юки', 'b:Аля']);
    expect(
      names(
        guessWho(
          faces,
          known,
          taken: {
            'a': {'Аля'},
          },
          not: {
            'b': {'Аля'},
          },
        ),
      ),
      ['a:Юки'],
    );
  });

  test('faces with no name go together by themselves', () {
    const at = Box(0, 0, 1, 1);
    final g = groupFaces([
      for (var i = 0; i < 5; i++) Face('x$i', at, look(1, i)),
      for (var i = 0; i < 3; i++) Face('y$i', at, look(2, i)),
      Face('z', at, look(3)),
    ]);
    expect([for (final l in g) l.length], [5, 3]);
  });

  test('heads: the surer one of two at one place', () {
    final (n, out) = (3, Float32List(15));
    void put(int i, List<double> v) {
      for (var k = 0; k < 5; k++) {
        out[k * n + i] = v[k];
      }
    }

    put(0, [100, 100, 40, 40, 0.6]);
    put(1, [102, 101, 40, 40, 0.9]);
    put(2, [300, 100, 40, 40, 0.2]);
    final h = headsFrom(out, n, 640, 320);
    expect(h.single.$2, closeTo(0.9, 1e-6));
    expect(h.single.$1.l, closeTo(82 / 640, 1e-6));
  });

  test('an album gathers itself: any of them, or all on one photo', () async {
    final (_, v) = await newVault();
    Attachment pic(String id) => Attachment(
      id: id,
      kind: AttachmentKind.image,
      name: '$id.jpg',
      size: 10,
      createdAt: DateTime(2026, 1, id.codeUnitAt(0) - 96),
    );
    final n = await v.createNode(NodeType.note, null, title: 'Кадры');
    n.attachments.addAll([pic('a'), pic('b'), pic('c'), pic('d')]);
    await v.save(n);
    final alya = await v.createNode(
      NodeType.note,
      null,
      title: 'Аля',
      template: 'character',
    );
    final masha = v.nameForMarks('Маша');
    expect(v.nameForMarks(' маша '), masha);
    await v.markWho(['a', 'b'], alya.id);
    await v.markWho(['b', 'c'], masha);
    List<String> of(MediaAlbum al) => [
      for (final (_, a) in v.albumMedia(al)) a.id,
    ];
    final any = await v.createAlbum('Любая');
    any.who = [alya.id, masha];
    final both = await v.createAlbum('Вместе');
    both
      ..who = [alya.id, masha]
      ..whoAll = true;
    expect(of(any), ['a', 'b', 'c']);
    expect(of(both), ['b']);

    // Marked later: comes by itself; taken out by hand: stays out; put in
    // by hand: stays in.
    await v.markWho(['d'], masha);
    expect(of(any), ['a', 'b', 'c', 'd']);
    await v.takeFromAlbum(any, {'c'});
    expect(of(any), ['a', 'b', 'd']);
    expect(await v.addToAlbum(both, [MediaRef(n.id, 'c')]), 1);
    expect(of(both), ['c', 'b']);
    expect(await v.addToAlbum(any, [MediaRef(n.id, 'c')]), 1);
    expect(of(any), containsAll(['a', 'b', 'c', 'd']));

    // Kept as it is over a restart.
    final again = MediaLibrary.fromJson(v.media.toJson());
    expect(again.who['b'], {alya.id, masha});
    expect(again.filesOf(again.album(any.id)!), {'a', 'b', 'c', 'd'});
    expect(again.album(both.id)!.whoAll, isTrue);

    // The mark goes to a note made later, albums included.
    final note = await v.createNode(NodeType.note, null, title: 'Мария');
    await v.moveWho(masha, note.id);
    expect(any.who, [alya.id, note.id]);
    expect(v.whoShown().keys, [alya.id, note.id]);

    // A closed album: its photos, and those marked only there, are not seen.
    await v.setAlbumPassword(both, 'секрет1');
    v.unlockedAlbums.clear();
    expect(v.hiddenMedia, {'b', 'c'});
    expect(v.whoShown()[alya.id]!.map((x) => x.$2.id), ['a']);
    // In the trash: gone from everywhere.
    await v.trash(n.id);
    expect(v.whoShown(), isEmpty);
  });

  test('two nearly as like, neither very: nobody is named', () {
    Int8List v(int a, int b, int c) => Int8List.fromList([a, b, c]);
    final known = {
      'Аля': [v(100, 0, 0)],
      'Юки': [v(0, 100, 0)],
    };
    List<String> who(Int8List l) => [
      for (final (_, w, _) in guessWho([
        Face('f', const Box(0, 0, 1, 1), l),
      ], known))
        w,
    ];
    expect(who(v(70, 68, 0)), isEmpty);
    expect(who(v(75, 40, 40)), ['Аля']);
  });
}
