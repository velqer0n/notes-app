import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/book_reader.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';

Uint8List u(String s) => Uint8List.fromList(utf8.encode(s));

/// Big enough to be a picture and not an ornament.
final pic = Uint8List.fromList([0xFF, 0xD8, ...List.filled(3000, 7)]);

final pic2 = Uint8List.fromList([0xFF, 0xD8, ...List.filled(3000, 9)]);

Uint8List zip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((n, b) => a.add(ArchiveFile.bytes(n, b)));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

String err(void Function() f) {
  try {
    f();
  } on BookError catch (e) {
    return e.message;
  }
  return '';
}

void main() {
  group('cleaning', () {
    test('one blank line stays, more become one', () {
      final (t, n) = tidyText(
        'Например вот так\n\nи так\n\n\n\n\n\nА вот так много\nсразу',
      );
      expect(t, 'Например вот так\n\nи так\n\nА вот так много\nсразу');
      expect(n, 4);
      expect(tidyText('а\n \u00a0\n\t\nб').$1, 'а\n\nб');
    });

    test('a text torn at one width is joined, with its hyphens', () {
      const torn =
          '  Он шёл по улице и думал о том, что было вчера и что ещё\n'
          'будет завтра, если дождь так и не кончится до самого ве-\n'
          'чера. Фонари горели через один, и в лужах плавали жёлтые\n'
          'пятна света, которые дрожали каждый раз, когда мимо кто-\n'
          'то проходил быстрым шагом, не глядя по сторонам совсем.\n'
          '  Дверь открылась, и на пороге появилась женщина в старом\n'
          'пальто, из кармана которого торчала сложенная вчетверо га-\n'
          'зета с большими буквами на первой странице, как всегда.\n'
          '— Входите, — сказала она и отступила в темноту коридора, а\n'
          'он всё стоял и не решался переступить через порог дома.\n';
      final t = tidyText(torn).$1;
      expect(t.split('\n').length, 3);
      expect(t, contains('до самого вечера. Фонари'));
      expect(t, contains('когда мимо кто-то проходил'));
      expect(t, contains('вчетверо газета'));
    });

    test('poems and chats are left as they are', () {
      const poem =
          'Я шёл один по тихой улице\nи слушал как шумит вода\n'
          'и мне казалось будто улица\nне кончится уж никогда\n'
          'я шёл и думал о хорошем\nо том чего уж не вернуть\n'
          'о том как был я всеми брошен\nи всё же продолжал свой путь';
      expect(tidyText(poem).$1, poem);
    });
  });

  test('fb2: names, chapters, notes left out, pictures and the cover', () {
    final b = readBook(
      u('''<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns:l="http://www.w3.org/1999/xlink"><description><title-info>
<genre>sf_action</genre><genre>sf</genre>
<author><first-name>Иван</first-name><last-name>Ветров</last-name></author>
<book-title>Клинок</book-title><annotation><p>О мече.</p></annotation>
<coverpage><image l:href="#c.jpg"/></coverpage></title-info></description>
<body><title><p>Клинок</p></title>
<section><title><p>Глава 1</p><p>Встреча</p></title>
<p>Он <emphasis>тихо</emphasis> вошёл<a type="note" l:href="#n1">[1]</a>.</p>
<empty-line/><empty-line/><empty-line/><p>Дождь & ветер.</p>
<image l:href="#p.jpg"/></section>
<section><title><p>Глава 2</p></title><p>Конец.</p></section></body>
<body name="notes"><section><p>Сноска</p></section></body>
<binary id="c.jpg">${base64.encode(pic)}</binary>
<binary id="p.jpg">${base64.encode(pic2)}</binary></FictionBook>'''),
      name: 'book.fb2',
    );
    expect((b.title, b.author, b.about), ('Клинок', 'Иван Ветров', 'О мече.'));
    expect(b.genres, ['Фантастика']);
    expect(b.cover, pic);
    expect(b.text, isNot(contains('Сноска')));
    final f = findParts(b.text);
    expect(f.map((p) => p.title), ['Глава 1. Встреча', 'Глава 2']);
    expect(f[0].text, startsWith('Он *тихо* вошёл.\n\nДождь & ветер.\n'));
    final n = Node(
      id: 'n',
      type: NodeType.note,
      title: '',
      data: {'template': 'story'},
    );
    addParts(
      n,
      f,
      DateTime(2026),
      pics: {b.pics.keys.single: Block(kind: BlockKind.image, ref: 'a1')},
    );
    expect(n.sections.first.blocks.last.ref, 'a1');
  });

  test('epub: chapters named by the text or by the contents', () {
    final b = readBook(
      zip({
        'META-INF/container.xml': utf8.encode(
          '<container><rootfiles><rootfile full-path="OPS/b.opf"/>'
          '</rootfiles></container>',
        ),
        'OPS/b.opf': utf8.encode(
          '<package xmlns:dc="d"><metadata><dc:title>Ранобэ</dc:title>'
          '<dc:creator>Автор</dc:creator></metadata><manifest>'
          '<item id="x" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
          '<item id="t" href="t/toc.xhtml"/>'
          '<item id="a" href="t/a%201.xhtml"/><item id="b" href="t/b.xhtml"/>'
          '<item id="c" href="i/c.jpg" properties="cover-image"/></manifest>'
          '<spine><itemref idref="t"/><itemref idref="a"/>'
          '<itemref idref="b"/></spine></package>',
        ),
        'OPS/toc.ncx': utf8.encode(
          '<ncx><navMap><navPoint><navLabel><text>Глава 2</text></navLabel>'
          '<content src="t/b.xhtml#s"/></navPoint></navMap></ncx>',
        ),
        'OPS/t/toc.xhtml': utf8.encode(
          '<html><body><p><a href="a">Глава 1 — очень длинное имя главы</a></p>'
          '<p><a href="b">Глава 2 — ещё одно длинное имя</a></p></body></html>',
        ),
        'OPS/t/a 1.xhtml': utf8.encode(
          '<html><head><title/></head><body><h1>Глава 1</h1><p>Раз&nbsp;два.</p>'
          '<p><img src="../i/c.jpg"/></p><p><img src="../i/p.jpg"/></p><p><b>Три</b></p></body></html>',
        ),
        'OPS/t/b.xhtml': utf8.encode(
          '<html><body><p>Глава 2</p><p>Четыре.</p></body></html>',
        ),
        'OPS/i/p.jpg': pic2,
        'OPS/i/c.jpg': pic,
      }),
      name: 'x.epub',
    );
    expect((b.title, b.author), ('Ранобэ', 'Автор'));
    expect(b.cover, pic);
    final f = findParts(b.text);
    expect(f.map((p) => p.title), ['Глава 1', 'Глава 2']);
    expect(f[0].text, 'Раз два.\n${b.pics.keys.single}\n**Три**');
    expect(f[1].text, 'Четыре.');
  });

  test('the list of its chapters does not become empty parts', () {
    String chapters(int n) => [
      for (var i = 1; i <= n; i++)
        '<h2>Глава $i.</h2><p>Текст главы $i.</p><h2>Примечание к части</h2>'
            '<p>Слово автора.</p>',
    ].join();
    String list(int n, String Function(String) as) => [
      for (var i = 1; i <= n; i++)
        '    <li>\n        ${as('Глава $i.')}\n    </li>\n',
    ].join();
    Book epub(String first) => readBook(
      zip({
        'META-INF/container.xml': utf8.encode(
          '<container><rootfiles><rootfile full-path="b.opf"/></rootfiles>'
          '</container>',
        ),
        'b.opf': utf8.encode(
          '<package xmlns:dc="d"><metadata><dc:title>Выбор</dc:title></metadata>'
          '<manifest><item id="a" href="a.xhtml"/><item id="b" href="b.xhtml"/>'
          '</manifest><spine><itemref idref="a"/><itemref idref="b"/></spine>'
          '</package>',
        ),
        'a.xhtml': utf8.encode('<html><body>$first</body></html>'),
        'b.xhtml': utf8.encode('<html><body>${chapters(66)}</body></html>'),
      }),
      name: 'x.epub',
    );
    // On a page with other words, where links do not give it away.
    final b = epub(
      '<p>О чём это: длинное описание рассказа, которое стоит перед ним.</p>'
      '<h2>Содержание</h2><ul>${list(66, (t) => '<span>$t</span>')}</ul>',
    );
    expect(b.contents, isTrue);
    final f = findParts(b.text);
    expect(f, hasLength(1 + 66 * 2));
    expect(f.first.text, startsWith('О чём это'));
    expect(f.every((p) => p.text.isNotEmpty && p.volume.isEmpty), isTrue);
    expect((f[1].title, f[1].text), ('Глава 1.', 'Текст главы 1.'));
    // On a page of its own, laid out with more spaces than words.
    final own = epub(
      '<h2>Содержание</h2><ul>${list(66, (t) => '<a href="b.xhtml">$t</a>')}</ul>',
    );
    expect(findParts(own.text), hasLength(66 * 2));
  });

  test('chapters are not taken for their own list', () {
    for (final t in [
      // Planned, not written yet.
      '# Глава 1\n\n# Глава 2\n\n# Глава 3\n\n# Глава 4\n\nТекст.',
      '# Том 1\n\n## Глава 1\n\nРаз.\n\n# Том 2\n\n## Глава 1\n\nДва.',
      '# Глава 1\n\n— Да.\n\n— Нет.\n\n— Да.\n\n# Глава 2\n\n— Да.',
    ]) {
      expect(dropContents(t), (t, false));
    }
    // Names that are no «Глава», pages after them, volumes among them.
    final (t, was) = dropContents(
      'Оглавление\n\nТом 1\nУтро\nГлава 2 ..... 14\nВечер\n\n# Том 1\n\n'
      '## Утро\n\nРаз.\n\n## Глава 2. Встреча\n\nДва.\n\n## Вечер\n\nТри.',
    );
    expect(was, isTrue);
    expect(findParts(t).map((p) => (p.volume, p.title)), [
      ('Том 1', 'Утро'),
      ('', 'Глава 2. Встреча'),
      ('', 'Вечер'),
    ]);
  });

  test('docx: Russian heading styles, italics, a missing name', () {
    final b = readBook(
      zip({
        'word/document.xml': utf8.encode(
          '<w:document xmlns:w="w"><w:body>'
          '<w:p><w:pPr><w:pStyle w:val="1"/></w:pPr><w:r><w:t>Утро</w:t></w:r></w:p>'
          '<w:p><w:r><w:t xml:space="preserve">Он </w:t></w:r>'
          '<w:r><w:rPr><w:i/></w:rPr><w:t>тихо</w:t></w:r>'
          '<w:r><w:rPr><w:i w:val="0"/></w:rPr><w:t xml:space="preserve"> встал.</w:t></w:r></w:p>'
          '<w:p/><w:p/><w:p/><w:p><w:r><w:t>Вышел.</w:t></w:r></w:p>'
          '</w:body></w:document>',
        ),
        'word/styles.xml': utf8.encode(
          '<w:styles xmlns:w="w"><w:style w:styleId="1">'
          '<w:name w:val="heading 1"/></w:style></w:styles>',
        ),
      }),
      name: 'Мой_рассказ.docx',
    );
    expect(b.title, 'Мой рассказ');
    expect(b.text, '# Утро\nОн *тихо* встал.\n\nВышел.');
  });

  test('a page: the story without menus, comments and the site name', () {
    final long = 'Он шёл долго, и дорога всё не кончалась, а ветер был тёплый.';
    final b = readBook(
      u(
        '<html><head><meta charset="utf-8"><title>x</title>'
        '<meta property="og:title" content="Дорога | Сайт">'
        '<meta property="og:site_name" content="Сайт"></head><body>'
        '<nav>Главная Войти</nav><div class="menu"><p>Реклама и меню</p></div>'
        '<div id="text"><p>$long</p><p>$long <i>Правда</i>.</p>'
        '<p>$long</p></div>'
        '<div class="comments"><p>Первый нах! Очень понравилось, автор</p></div>'
        '<footer>© Сайт</footer></body></html>',
      ),
      type: 'text/html',
    );
    expect(b.title, 'Дорога');
    expect(b.text, '$long\n\n$long *Правда*.\n\n$long');
  });

  test('a page of bare <br> lines, written in Windows-1251', () {
    final src =
        '<html><head><meta charset="windows-1251"><title>Дом</title></head>'
        '<body><div><a href="/">На главную</a></div><div>Первая строка рассказа '
        'о доме.<br><br><br><br>Вторая строка рассказа о доме.</div></body>';
    final bytes = Uint8List.fromList([
      for (final c in src.runes)
        c < 0x80
            ? c
            : c >= 0x410 && c < 0x450
            ? c - 0x410 + 0xC0
            : 0x3F,
    ]);
    final b = readBook(bytes, type: 'text/html');
    expect(b.title, 'Дом');
    expect(
      b.text,
      'Первая строка рассказа о доме.\n\nВторая строка рассказа о доме.',
    );
  });

  test('an old library page in KOI8-R', () {
    final b = readBook(
      Uint8List.fromList([
        ...latin1.encode('<html><body><pre>'),
        ...[
          244,
          163,
          205,
          206,
          217,
          202,
          32,
          196,
          207,
          205,
          32,
          211,
          212,
          207,
          209,
          204,
          32,
          213,
          32,
          196,
          207,
          210,
          207,
          199,
          201,
        ],
        ...latin1.encode('</pre></body></html>'),
      ]),
      type: 'text/html; charset=koi8-r',
    );
    expect(b.text, 'Тёмный дом стоял у дороги');
  });

  test('what cannot be read says so', () {
    expect(err(() => readBook(u('%PDF-1.7 xx'))), contains('PDF'));
    expect(
      err(() => readBook(Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 1]))),
      contains('.docx'),
    );
    expect(
      err(() => readBook(Uint8List.fromList([1, 0, 0, 2]))),
      contains('не текст'),
    );
    expect(
      err(() => readBook(Uint8List.fromList([0x50, 0x4B, 3, 4, 9]))),
      isNotEmpty,
    );
    expect(err(() => readBook(u('  \n '), name: 'a.txt')), contains('Текста'));
  });

  test('a zipped fb2 is read, a picture letter in a text is not one', () {
    final b = readBook(
      zip({'Имя.txt': utf8.encode('Текст\uE000 тут')}),
      name: 'x.zip',
    );
    expect((b.title, b.text), ('Имя', 'Текст тут'));
  });

  test('a story of one unnamed part is just its text', () {
    final n = Node(
      id: 'n',
      type: NodeType.note,
      title: 'Дом',
      data: {'template': 'story'},
    );
    addParts(n, findParts('Стоял дом.\n\n\n\nДавно.'), DateTime(2026));
    expect(storyText(n), 'Дом\n\n\nСтоял дом.\n\n\n\nДавно.');
    expect(extraBlanks(n), 2);
    dropExtraBlanks(n);
    expect(n.sections.single.text, 'Стоял дом.\n\nДавно.');
    expect(extraBlanks(n), 0);
  });
}
