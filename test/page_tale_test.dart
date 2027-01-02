import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/book_reader.dart';

const _base = 'https://tales.site/readfic/118';

String _around(String middle) =>
    '''
<html><head><title>Синий кит — Сказки</title>
<meta property="og:title" content="Синий кит"><meta property="og:description" content="О ките."></head><body>
<header><a href="/">Войти</a><a href="/top">ТОП</a></header>
<h1>Синий кит</h1>
<div class="hat"><a class="creator-username" itemprop="author" href="/authors/5">Аист</a><span>автор</span>
<div><b>Размер:</b> 145 страниц, 15 частей</div><div><b>Описание:</b> <div>О ките.</div></div>
<div><b>Публикация на других ресурсах:</b> Уточнять у автора</div></div>
<div><a href="/readfic/118/comments">1745</a><a href="/collections/1">В сборник</a></div>
<h3>Награды от читателей</h3><p>Отличная работа!</p>
<section><h3>Промо</h3><a href="/readfic/777"><img src="/c/777.jpg"></a><a href="/readfic/777">Чужая сказка</a></section>
$middle
<footer>Новости сайта. Права на все произведения принадлежат авторам.</footer></body></html>''';

final _lines = [
  for (var i = 1; i < 12; i++)
    'Строка $i: кит плыл над синим морем и думал о береге, где его ждали.',
];

String get _card => '''
<div class="x7f"><div><span>Промо</span><a href="/readfic/555"><img src="/c/555.jpg"></a>
<div>Ориджиналы</div><div><a href="/readfic/555">Три чужих оборота</a></div></div></div>''';

String _body({bool tags = true, String art = ''}) {
  final l = [..._lines];
  return tags
      ? '${l.take(5).map((x) => '<p>$x</p>').join()}$_card$art${l.skip(5).map((x) => '<p>$x</p>').join()}'
      : '${l.take(5).join('\n\n')}\n$_card\n${l.skip(5).join('\n')}';
}

String _part(
  String title, {
  String cls = 'class="js-part-text part_text"',
  bool tags = true,
  String first = '',
  String art = '',
}) => _around('''
<article><div class="title-area"><h2>$title</h2></div>
<div class="part-date">6 марта 2022 г., 07:51</div>
<div class="part-comment-top"><strong>Примечания:</strong><div>Спасибо всем, кто читает! Кошелёк: 4100.</div></div>
<div id="content" $cls>$first${_body(tags: tags, art: art)}</div>
<div class="part-comment-bottom"><strong>Примечания:</strong><div>Дальше через неделю.</div></div></article>
<div class="comments-block"><div>Читатель</div><p>Это было прекрасно, автор, жду продолжения каждый день и перечитываю прошлые!</p>
<div>Другой</div><p>Официальный девятый отзыв о том, как мне понравилась эта глава сегодня утром.</p></div>
<a href="/readfic/118/902">Следующая часть</a>''');

void main() {
  test('the list of parts: in order, without dates and cards', () {
    final l = readTale(
      _around('''
<a href="/readfic/118/901#part_content">Начать читать</a>
<ul class="list-of-parts">${[
        for (final (i, n) in ['Глава 01.', 'Пролог', '3', 'Часть 4. Берег'].indexed) '<li><a href="/readfic/118/90${i + 1}#part_content"><h3>$n</h3></a><div>6 марта 2022 г., 07:51 | <a href="/readfic/118/90${i + 1}/comments">Отзывы: 115</a></div></li>',
      ].join()}</ul>'''),
      _base,
    );
    expect(l.title, 'Синий кит');
    expect(l.author, 'Аист');
    expect(l.about, 'О ките.');
    expect(l.text, isEmpty);
    expect(
      [for (final (i, p) in l.parts.indexed) taleName(p.title, i)],
      ['Глава 01', 'Пролог', 'Часть 3', 'Часть 4. Берег'],
    );
    expect(l.parts.first.url, '$_base/901');
  });

  for (final (how, cls, tags) in [
    ('named by the site', 'class="js-part-text part_text"', true),
    ('lines of its own', 'class="part_text"', false),
    ('a site not known', 'class="q9"', true),
  ]) {
    test('from the first word to the last: $how', () {
      final t = readTale(_part('Пролог', cls: cls, tags: tags), '$_base/901');
      expect(t.part, 'Пролог');
      final l = [
        for (final x in t.text.split('\n'))
          if (x.trim().isNotEmpty) x,
      ];
      expect(l, _lines);
      expect(t.pics, isEmpty);
      expect(t.notes, contains('Кошелёк'));
      expect(t.notes, contains('через неделю'));
      expect(t.notes, isNot(contains('прекрасно')));
      expect(t.shut, isFalse);
      expect(t.next, '$_base/902');
    });
  }

  test('a name that stands in the first line of the text', () {
    for (final (head, first, want) in [
      ('Часть 1', '<p><b>Глава 1. Встреча</b></p>', 'Глава 1. Встреча'),
      ('1', '<p>Пролог</p>', 'Пролог'),
      ('Часть 2', '<p>Часть 2</p>', 'Часть 2'),
      ('Берег', '<p>Берег</p>', 'Берег'),
      ('Часть 1. Пролог', '', 'Часть 1. Пролог'),
    ]) {
      final t = readTale(_part(head, first: first), '$_base/901');
      expect(taleName(t.part, 0), want);
      expect(t.text, startsWith('Строка 1'), reason: head);
    }
  });

  test('a story of one page has no «Часть 1» over it', () {
    final t = readTale(_part('Часть 1'), _base);
    final b = bookOfTale(t, [(taleName(t.part, 0), t)], source: _base);
    expect(b.found.single.title, '');
    expect(b.title, 'Синий кит');
    expect(b.text, startsWith('Строка 1'));
  });

  test('drawings of the author stay in their places, ads do not', () {
    final t = readTale(
      _part(
        'Часть 1',
        art:
            '<p><img src="/art/kit.jpg"></p>'
            '<p>Мой <a href="https://i.pics.site/more.png">арт моря</a></p>'
            '<a href="https://shop.site/buy"><img src="/b.jpg"></a>'
            '<p>Реклама</p><ins>Купите</ins>',
      ),
      '$_base/901',
    );
    expect(t.pics.values, [
      'https://tales.site/art/kit.jpg',
      'https://i.pics.site/more.png',
    ]);
    expect(t.text, contains('арт моря'));
    expect(t.text, isNot(contains('Реклама')));
    expect(t.text, isNot(contains('Купите')));
  });

  test('a page that forbids copying is left alone', () {
    for (final x in [
      'class="part_text noselect"',
      'class="part_text" style="user-select: none"',
      'class="part_text" oncopy="return false"',
    ]) {
      expect(readTale(_part('Часть 1', cls: x), '$_base/901').shut, isTrue);
    }
    expect(isShutSite('https://author.today/reader/1/2'), isTrue);
    expect(isTextSite('https://ficbook.net/readfic/1'), isTrue);
    expect(isTextSite('https://notficbook.net/readfic/1'), isFalse);
  });

  test('a list to choose from', () {
    final t = readTale(
      '''
<body><h2 class="title heading">Blue Pond</h2><a rel="author" href="/u">Tori</a>
<form><select name="selected_id" id="selected_id"><option value="11">1. Chapter 1</option><option value="12">2. The Shore</option></select></form>
<div id="chapters"><div class="chapter"><div class="chapter preface group"><h3 class="title"><a href="/works/7/chapters/12">Chapter 2</a>: The Shore</h3></div>
<div class="userstuff module" role="article"><h3 class="landmark heading">Chapter Text</h3>${_lines.map((l) => '<p>$l</p>').join()}</div></div></div></body>''',
      'https://archive.site/works/7/chapters/12',
    );
    expect(t.parts.map((p) => p.url), [
      'https://archive.site/works/7/chapters/11',
      'https://archive.site/works/7/chapters/12',
    ]);
    expect(t.text, isNot(contains('Chapter Text')));
    expect(t.text, startsWith('Строка 1'));
    expect(t.part, contains('The Shore'));
  });

  test('many parts: names, pictures by their places, notes when asked', () {
    final a = readTale(
      _part('Пролог', art: '<img src="/art/a.jpg">'),
      '$_base/901',
    );
    final c = readTale(_part('2', art: '<img src="/art/b.jpg">'), '$_base/902');
    final b = bookOfTale(
      a,
      [('Пролог', a), ('Часть 2', c)],
      notes: true,
      source: _base,
    );
    expect([for (final p in b.found) p.title], ['Пролог', 'Часть 2']);
    expect(b.found.first.text, contains('Примечания автора'));
    expect(b.found.first.text, isNot(contains('\uE000')));
  });
}
