import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/tmdb.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

ShikiItem _item(int id, String kind) => ShikiItem(
  ref: ShikiRef(id),
  name: 'X$id',
  russian: 'Икс$id',
  kind: kind,
  year: 2015,
  episodes: 1,
  status: 'released',
  image: '$shikiBase/system/animes/original/$id.jpg',
);

void main() {
  setUp(() {
    shikiPause = Duration.zero;
    resetShikiPictures();
  });
  tearDown(() {
    posterSources = PosterSource.values;
    tmdbKey = '';
  });

  for (final (only, filmFound) in [
    (PosterSource.tmdb, false),
    (PosterSource.tmdb, true),
    (PosterSource.kitsu, false),
  ]) {
    test('filled from the note with only ${only.name} (film found: '
        '$filmFound): the extras keep the posters they had', () async {
      posterSources = [only];
      tmdbKey = '0123456789abcdef0123456789abcdef';
      final (_, v) = await newVault();
      final dir = await tempDir();
      final s = FakeServices(dir);
      if (filmFound) {
        s.web[tmdbSearchUrl(tmdbKey, 'Икс5', movie: true, year: 2015)] = {
          'results': [
            {
              'id': 1,
              'poster_path': '/film.jpg',
              'original_language': 'ja',
              'release_date': '2015-09-19',
            },
          ],
        };
      }
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Сердцу хочется кричать',
        template: 'title',
      );
      t.data['shiki'] = 'a5';
      Future<String> pic(String name) async {
        final f = File('${dir.path}/$name.jpg')
          ..writeAsBytesSync(name.codeUnits);
        final a = await v.addFileAttachment(
          t,
          f,
          kind: AttachmentKind.image,
          name: '$name.jpg',
        );
        noteShikiPic(t, a.id, false, src: PosterSource.shiki);
        return a.id;
      }

      final film = await pic('film');
      final ad1 = await pic('ad1');
      final ad2 = await pic('ad2');
      t.data['photoId'] = film;
      t.gallery = [film];
      t.titleParts = [
        TitlePart(kind: 'Фильм', count: 1, src: 'a5', poster: film),
        TitlePart(
          kind: 'Другое',
          count: 1,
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
      final all = [_item(5, 'movie'), _item(100, 'cm'), _item(101, 'cm')];
      final b = ShikiBundle(ShikiDetails(item: all.first), all, const []);
      final o = ShikiOptions()
        ..parts = {5, 100, 101}
        ..poster = true
        ..main = false
        ..supporting = false;
      final r = await applyShiki(v, s, t, b, o);
      final n = v.get(t.id)!;
      final ids = {for (final a in n.attachments) a.id};
      if (!filmFound) expect(n.str('photoId'), film);
      expect(n.titleParts.skip(1).map((p) => p.poster), [ad1, ad2]);
      expect(n.titleParts.first.poster, n.str('photoId'));
      for (final p in n.titleParts) {
        expect(ids.contains(p.poster), isTrue, reason: p.src);
      }
      // Which did not come and why, not only how many.
      expect(r.summary, contains('не дошло картинок'));
      expect(
        r.postersMissed.values.first,
        allOf(contains('у ${only.label} нет постера'), contains('прежний')),
      );
      expect(r.summary, contains(' — у ${only.label} нет постера'));
    });
  }

  for (final (width, small) in [(400, 0), (100, 1)]) {
    test('another site\'s poster $width wide: «на большие» is offered '
        'only for one really small', () async {
      posterSources = [PosterSource.tmdb];
      tmdbKey = '0123456789abcdef0123456789abcdef';
      final (_, v) = await newVault();
      final dir = await tempDir();
      final s = FakeServices(dir);
      s.web[tmdbSearchUrl(tmdbKey, 'Икс5', movie: true, year: 2015)] = {
        'results': [
          {
            'id': 1,
            'poster_path': '/film.jpg',
            'original_language': 'ja',
            'release_date': '2015-09-19',
          },
        ],
      };
      s.files['$tmdbImage/film.jpg'] = await (await writeImage(
        '${dir.path}/film.bmp',
        0x445566,
        width: width,
        height: width * 3 ~/ 2,
      )).readAsBytes();
      final t = await v.createNode(NodeType.note, null, template: 'title');
      final all = [_item(5, 'movie')];
      final r = await applyShiki(
        v,
        s,
        t,
        ShikiBundle(ShikiDetails(item: all.first), all, const []),
        ShikiOptions()
          ..parts = {5}
          ..poster = true
          ..main = false
          ..supporting = false,
      );
      expect(v.get(t.id)!.str('photoId'), isNotEmpty);
      expect(r.smallPics, small);
    });
  }
}
