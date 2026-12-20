import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/library_refresh.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

List<int> _png(int w, int h) => [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, //
  (w >> 24) & 255, (w >> 16) & 255, (w >> 8) & 255, w & 255, //
  (h >> 24) & 255, (h >> 16) & 255, (h >> 8) & 255, h & 255, //
  8, 6, 0, 0, 0, 0, 0, 0,
];

class _Sized extends FakeServices {
  _Sized(super.root);
  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    downloads.add(url);
    final w = int.parse(RegExp(r'w(\d+)').firstMatch(url)!.group(1)!);
    await target.writeAsBytes([..._png(w, w * 10 ~/ 7), ...url.codeUnits]);
  }
}

void main() {
  setUp(() => shikiPause = Duration.zero);
  for (final order in [
    const [
      PosterSource.tmdb,
      PosterSource.shiki,
      PosterSource.kitsu,
      PosterSource.anilist,
    ],
    const [PosterSource.tmdb],
    const [PosterSource.kitsu],
  ]) {
    test('only ${order.map((x) => x.name).join(', ')}: nothing there for the '
        'extras, their posters stay', () async {
      posterSources = order;
      tmdbKey = '0123456789abcdef0123456789abcdef';
      addTearDown(() {
        posterSources = PosterSource.values;
        tmdbKey = '';
      });
      resetShikiPictures();
      final (_, v) = await newVault();
      final dir = await tempDir();
      final s = _Sized(dir);
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Сердцу хочется кричать',
        template: 'title',
      );
      t.data['shiki'] = 'a5';
      Future<String> pic(String name, int w, bool big) async {
        final f = File('${dir.path}/$name-w$w.png')
          ..writeAsBytesSync(_png(w, w * 10 ~/ 7));
        final a = await v.addFileAttachment(
          t,
          f,
          kind: AttachmentKind.image,
          name: '$name.png',
        );
        noteShikiPic(t, a.id, big, src: PosterSource.shiki);
        return a.id;
      }

      final film = await pic('film', 700, true);
      final ad1 = await pic('ad1', 225, false);
      final ad2 = await pic('ad2', 225, false);
      t.gallery = [film];
      t.titleParts = [
        TitlePart(kind: 'Фильм', count: 1, src: 'a5', poster: film),
        TitlePart(
          kind: 'Другое',
          count: 2,
          src: 'a100',
          poster: ad1,
          extraSet: true,
        ),
        TitlePart(
          kind: 'Другое',
          count: 1,
          src: 'a101',
          poster: ad2,
          extraSet: true,
        ),
      ];
      await v.save(t);
      s.graphql = (_) => {
        'data': {
          'animes': [
            for (final (id, kind) in [
              ('5', 'movie'),
              ('100', 'cm'),
              ('101', 'cm'),
            ])
              {
                'id': id,
                'name': 'X$id',
                'russian': 'Икс$id',
                'status': 'released',
                'kind': kind,
                'episodes': 1,
                'airedOn': {'year': 2015},
                'poster': {
                  'originalUrl': '/uploads/poster/animes/$id/w700.png',
                },
              },
          ],
        },
      };
      final r = await refreshLibrary(v, s);
      final n = v.get(t.id)!;
      final ids = {for (final a in n.attachments) a.id};
      if (order.length > 1) expect(r.changes[t.id]!.$2, isNotEmpty);
      for (final p in n.titleParts) {
        expect(ids.contains(p.poster), isTrue, reason: p.src);
      }
      if (order.length == 1) {
        // Nothing changed: the report says what was looked at and why it
        // stayed, for this one title by name.
        final why = 'у ${order.single.label} нет постера';
        expect(r.kept[t.id]!.$2, [
          for (final p in n.titleParts.skip(1))
            '${partLabel(n, p)}: постер прежний — $why',
        ]);
        expect(
          r.summary,
          '«Сердцу хочется кричать»: изменений нет, оставлено как было: 2',
        );
      }
    });
  }
}
