import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/chapter_twins.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/web_chapters.dart';
import 'package:notty/data/web_photos.dart';

import 'helpers.dart';

void main() {
  late Vault v;
  late Node n;

  Future<Chapter> add(
    String number,
    List<int> pages, {
    String name = '',
    bool read = false,
  }) async {
    final z = Archive();
    for (final k in pages) {
      z.addFile(ArchiveFile('$k.png', 3, [k, k, 7]));
    }
    final f = File('${v.store.root.path}/made.zip');
    await f.writeAsBytes(ZipEncoder().encode(z));
    final a = await v.addFileAttachment(
      n,
      f,
      kind: AttachmentKind.file,
      name: 'x.cbz',
    );
    final c = Chapter(
      id: newId(),
      att: a.id,
      number: number,
      name: name,
      pages: pages.length,
      read: read,
    );
    setChapters(n, [...chaptersOf(n), c]);
    await v.save(n);
    return c;
  }

  setUp(() async {
    v = (await newVault()).$2;
    n = await v.createNode(NodeType.note, null, title: 'Кано');
  });

  test('the fullest of the same chapters stays, others go', () async {
    final short = await add('1', [0, 1, 2], read: true);
    final full = await add('1', [0, 1, 2, 3, 4]);
    // Another make of the same number, and another chapter with these pages.
    final other = await add('1', [20, 21]);
    final two = await add('2', [0, 1]);
    final extra = await add('', [30, 31], name: 'Экстра', read: true);
    final extra2 = await add('', [30, 31], name: 'экстра');
    n.data['web'] = {
      'https://a.site/k': {
        'got': {'https://a.site/r/1': short.id, 'https://a.site/r/2': two.id},
      },
    };
    setMangaPlace(n, (chapter: short.id, page: 2, into: 0));
    await v.save(n);

    final l = await sameChapters(v, n);
    expect(
      {for (final (keep, c) in l) (keep.id, c.id)},
      {(full.id, short.id), (extra.id, extra2.id)},
    );
    await dropSame(v, n, l);
    expect(
      {for (final c in chaptersOf(n)) c.id},
      {full.id, other.id, two.id, extra.id},
    );
    // New pages are not read yet; where it was left off is kept.
    expect(chaptersOf(n).firstWhere((c) => c.id == full.id).read, isFalse);
    expect(mangaPlace(n), (chapter: full.id, page: 2, into: 0.0));
    expect(cameFrom(n, 'https://a.site/r/1')?.id, full.id);
    expect(await sameChapters(v, n), isEmpty);
  });

  test('one address said in other ways', () {
    for (final x in const [
      'https://www.a.site/reader/12/3456',
      'https://a.site/readcomix/12/3456.html',
      'https://a.site/readcomix/12/3456.html#3',
    ]) {
      expect(chapterKey(x), chapterKey('https://a.site/reader/12/3456/'));
    }
    expect(
      chapterKey('https://a.site/read/7/902.html'),
      isNot(chapterKey('https://a.site/read/7/903.html')),
    );
    expect(
      chapterKey('https://a.site/r?id=1'),
      isNot(chapterKey('https://a.site/r?id=2')),
    );
  });

  test('pages are known by the list even if none looked like one', () {
    WebPhoto p(String u) => WebPhoto(key: u, url: u, thumb: u);
    final l = withListed(
      const [],
      [for (var i = 0; i < 9; i++) 'https://a.site/p/$i.png'],
      all: [p('https://a.site/ad.png'), p('https://a.site/p/0.png')],
    );
    expect(l, hasLength(9));
    expect(l.last.url, 'https://a.site/p/8.png');
  });
}
