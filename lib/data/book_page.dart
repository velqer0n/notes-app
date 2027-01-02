part of 'book_reader.dart';

/// A part of a story as its site lists it.
class PagePart {
  final String url, title;
  const PagePart(this.url, this.title);
}

/// What a page with a story on it holds: the text from its first word to the
/// last, and apart from it everything that stands around.
class PageTale {
  String title = '', author = '', about = '';

  /// How the part on this page is called, '' = it is not.
  String part = '';

  /// Empty: a list of parts, or a page that shows no text.
  String text = '';

  /// What the author says before and after the part.
  String notes = '';

  /// Pictures of [text] by their letters.
  final Map<String, String> pics = {};

  /// All parts in their order, when the page lists them; the page after this
  /// one, when it only leads on.
  List<PagePart> parts = [];
  String next = '';

  /// The page does not let its text be copied.
  bool shut = false;
}

/// Sites that are made of text: there a list of links is a list of parts.
const _textSites = {
  'ficbook.net', 'archiveofourown.org', 'samlib.ru', 'proza.ru', //
  'fanfics.me', 'royalroad.com', 'lib.ru', 'hogwartsnet.ru', 'snapetales.com',
};

/// The author decides there whether a book may be taken, and gives it as a
/// file when it may.
const _shutSites = {'author.today', 'litnet.com', 'litres.ru', 'litmarket.ru'};

bool _siteIn(Set<String> l, String url) {
  final h = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  return l.any((s) => h == s || h.endsWith('.$s'));
}

bool isTextSite(String url) => _siteIn(_textSites, url);
bool isShutSite(String url) => _siteIn(_shutSites, url);

/// Where a story's text stands on sites that say so.
const _bodies = [
  '#chapters [role=article]',
  '[itemprop=articleBody]',
  '.part_text',
  '.js-part-text',
  '#chapters .userstuff',
  '#storytext',
  '.chapter-text',
  '.chapter-content',
  '.chapter__content',
  '.reader-text',
  '.text-content',
  '.entry-content',
];

final _adRe = RegExp(
  r'(?:^|[\s_-])(?:ads?|adv|advert\w*|adfox\w*|adsbygoogle|banner\w*|rtb\w*|'
  r'yandex\w*|promo\w*|sponsor\w*|partner\w*|teaser\w*|share|social|'
  r'subscribe|donat\w*|buttons?|toolbar|tooltip|popup|modal)(?:$|[\s_-])',
  caseSensitive: false,
);
final _adLine = RegExp(
  r'^(?:реклама|рекламный блок|на правах рекламы|advertisement|sponsored|'
  r'продолжение (?:после|ниже)(?: рекламы)?|скрыть рекламу|отключить рекламу|'
  r'реклама[:.].{0,80}|erid[:\s].*)$',
  caseSensitive: false,
);
final _noteRe = RegExp(
  r'(?:^|[\s_-])(?:part-comment\S*|author-?s?-?notes?|notes?|endnotes?|'
  r'end-notes|foreword|afterword|preface)(?:$|[\s_-])',
  caseSensitive: false,
);
final _noteHead = RegExp(
  r"^(?:примечани[ея](?: автора)?|от автора|слова автора|авторские примечания|"
  r"(?:(?:author's?|chapter|end) )?notes?|a/n)(?: \(.{0,40}\))?[:.]?$",
  caseSensitive: false,
);

/// Headings of a page that name no part.
final _otherHead = RegExp(
  r'^(?:примечани|описани|аннотаци|комментари|посвящ|публикаци|содержан|'
  r'оглавлен|отзыв|метки|похож|наград|пэйринг|пейринг|фэндом|фандом|размер|'
  r'статус|рейтинг|направлен|автор|соавтор|бета|другие|ещё|еще|вам может|'
  r'работа|настройк|меню|подпис|поделит|chapter text|summary|notes|comments|'
  r'work text|actions|navigation|recommend|related|share)',
  caseSensitive: false,
);

/// «Часть», «Глава», «3», «Ch. 3»: a number and no name.
final _bareName = RegExp(
  r'^(?:(?:часть|глава|chapter|part|ch\.?)\s*)?(?:№\s*)?\d{0,4}[.:)]?$',
  caseSensitive: false,
);

String _place(String url, String href) {
  try {
    final u = Uri.parse(url).resolve(href.trim());
    return u.scheme.startsWith('http') && u.host.isNotEmpty
        ? u.removeFragment().toString()
        : '';
  } catch (_) {
    return '';
  }
}

String _plain(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// The address a story's parts hang on: of its own page or of any part.
List<String> _steps(String url) => [
  for (final s in Uri.tryParse(url)?.pathSegments ?? const <String>[])
    if (s.isNotEmpty) s,
];

/// What a link of a list says: without the date and the count of comments.
String _label(dom.Element a) {
  final own = a.querySelector('h1,h2,h3,h4,h5,[class*=title],[class*=name]');
  return _line((own ?? a).text)
      .replaceFirst(
        RegExp(
          r'\s+\(?\d{1,2}[ .](?:[а-яё]+|[a-z]+|\d{1,2})[ .,]\s?\d{4}.*$',
          caseSensitive: false,
        ),
        '',
      )
      .replaceFirst(RegExp(r'\s*\(?\d{4}-\d\d-\d\d\)?$'), '')
      .trim();
}

List<PagePart> _partsOn(dom.Document doc, String url) {
  final here = _steps(url);
  final host = Uri.tryParse(url)?.host ?? '';
  // A list to choose from: every part is there, and nothing else.
  for (final s in doc.querySelectorAll('select')) {
    final l = s.querySelectorAll('option');
    final known = '${s.id} ${s.attributes['name'] ?? ''} ${s.className}';
    if (l.length < 2 ||
        !RegExp(
          r'chapter|part|selected_id|глав',
          caseSensitive: false,
        ).hasMatch(known)) {
      continue;
    }
    final out = <PagePart>[];
    for (final o in l) {
      final v = o.attributes['value'] ?? '';
      var u = '';
      if (v.contains('/')) {
        u = _place(url, v);
      } else if (RegExp(r'^\d+$').hasMatch(v)) {
        final i = here.indexOf('chapters');
        final work = i > 0 ? here.take(i) : here;
        u = Uri(
          scheme: 'https',
          host: host,
          pathSegments: [...work, 'chapters', v],
        ).toString();
      }
      if (u.isNotEmpty) out.add(PagePart(u, _line(o.text)));
    }
    if (out.length == l.length) return out;
  }
  // Links that hang on this very page, or on the one over it.
  List<PagePart> under(List<String> base) {
    final by = <String, PagePart>{};
    for (final a in doc.querySelectorAll('a[href]')) {
      final u = _place(url, a.attributes['href']!);
      final p = Uri.tryParse(u);
      if (p == null || p.host != host) continue;
      final s = _steps(u);
      if (s.length != base.length + 1 && s.length != base.length + 2) continue;
      if (!List.generate(base.length, (i) => s[i] == base[i]).every((x) => x)) {
        continue;
      }
      final last = s.last;
      if (!RegExp(r'\d').hasMatch(last) ||
          s.length == base.length + 2 &&
              !RegExp(r'^(?:chapters?|parts?)$').hasMatch(s[base.length])) {
        continue;
      }
      final key = p.replace(query: '').toString();
      final t = _label(a);
      final had = by[key];
      // «Читать», «Начать» lead to the first part too.
      final said = t.length > 120 || _goRe.hasMatch(t) ? '' : t;
      if (had == null || had.title.isEmpty && said.isNotEmpty) {
        // The list itself tells the order, and not a button over it.
        if (had != null) by.remove(key);
        by[key] = PagePart(u.split('?').first, said);
      }
    }
    return by.values.toList();
  }

  if (here.isEmpty) return const [];
  bool work(List<String> b) =>
      b.isNotEmpty && (b.length > 1 || RegExp(r'\d').hasMatch(b.first));
  final own = work(here) ? under(here) : const <PagePart>[];
  if (own.length > 1) return own;
  final up = here.sublist(0, here.length - 1);
  if (up.isNotEmpty && const {'chapters', 'chapter'}.contains(up.last)) {
    up.removeLast();
  }
  if (work(up) && RegExp(r'\d').hasMatch(here.last)) {
    // Books of one shelf stand side by side too: only under a name of a work.
    if (RegExp(r'\d').hasMatch(up.last) || up.length > 1) {
      final l = under(up);
      if (l.length > 1 && l.any((p) => _sameUrl(p.url, url))) return l;
    }
  }
  return own;
}

final _goRe = RegExp(
  r'^(?:читать.*|начать.*|продолжить.*|скачать.*|комментари.*|отзыв.*|'
  r'следующ.*|предыдущ.*|вперёд|назад|next.*|prev.*|read.*|start.*|'
  r'\d+ (?:комментари|отзыв).*|[←→«»<>]+)$',
  caseSensitive: false,
);

bool _sameUrl(String a, String b) {
  String bare(String s) => s
      .split('#')
      .first
      .split('?')
      .first
      .replaceFirst(RegExp(r'^https?://(?:www\.|m\.)?'), '')
      .replaceFirst(RegExp(r'/$'), '');
  return bare(a) == bare(b);
}

String _nextOn(dom.Document doc, String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  for (final a in [
    ...doc.querySelectorAll('link[rel=next],a[rel=next]'),
    ...doc
        .querySelectorAll('a[href]')
        .where(
          (a) => RegExp(
            r'^[«‹<\s]*(?:следующая(?: глава| часть| страница)?|'
            r'(?:глава|часть) вперёд|вперёд|next(?: chapter| part)?)[\s→»›>]*$',
            caseSensitive: false,
          ).hasMatch(_line(a.text)),
        ),
  ]) {
    final u = _place(url, a.attributes['href'] ?? '');
    if (u.isNotEmpty && Uri.parse(u).host == host && !_sameUrl(u, url)) {
      return u;
    }
  }
  return '';
}

/// Words of [e] that may not be picked by a finger: the site forbids taking
/// them.
bool _noCopy(dom.Element? e) {
  for (var x = e; x != null; x = x.parent) {
    final style = (x.attributes['style'] ?? '').replaceAll(' ', '');
    if (style.contains('user-select:none') ||
        RegExp(
          r'(?:^|[\s_-])(?:no-?select|no-?copy|unselectable|disable-?select)'
          r'(?:$|[\s_-])',
          caseSensitive: false,
        ).hasMatch(x.className) ||
        [
          for (final k in const ['oncopy', 'onselectstart', 'oncut'])
            x.attributes[k] ?? '',
        ].any((v) => v.contains('false'))) {
      return true;
    }
  }
  return false;
}

/// Lines kept only by the page's look («white-space: pre»): made real ones.
void _ownLines(dom.Element body) {
  final texts = <dom.Text>[];
  void walk(dom.Node n) {
    if (n is dom.Text) texts.add(n);
    if (n is dom.Element && const {'script', 'style'}.contains(n.localName)) {
      return;
    }
    n.nodes.forEach(walk);
  }

  walk(body);
  final real = body.querySelectorAll('p,br').length;
  final torn = texts.fold(
    0,
    (n, t) => n + RegExp(r'\S[ \t]*\r?\n').allMatches(t.text).length,
  );
  if (torn < 3 || real * 2 > torn) return;
  for (final t in texts) {
    final l = t.text.split(RegExp(r'\r?\n'));
    if (l.length < 2) continue;
    final parent = t.parentNode;
    if (parent == null) continue;
    for (final (i, s) in l.indexed) {
      if (i > 0) parent.insertBefore(dom.Element.tag('br'), t);
      if (s.isNotEmpty) parent.insertBefore(dom.Text(s), t);
    }
    t.remove();
  }
}

/// The story of the page at [url]: where it begins and ends, what its part
/// is called, which other parts there are.
PageTale readTale(String source, String url) {
  final doc = html.parse(source);
  final out = PageTale();
  final plain = readPage(source);
  out
    ..title = plain.title
    ..author = plain.author;
  final h1 = _line(doc.querySelector('h1')?.text ?? '');
  String meta(String key) => _line(
    doc
            .querySelector('meta[property="$key"],meta[name="$key"]')
            ?.attributes['content'] ??
        '',
  );
  final body = doc.body;
  if (body == null) return out;
  out
    ..about = _line(
      doc.querySelector('.summary .userstuff,[itemprop=description]')?.text ??
          meta('og:description'),
    )
    ..parts = _partsOn(doc, url)
    ..next = _nextOn(doc, url);

  for (final e in body.querySelectorAll(
    'script,style,noscript,iframe,ins,svg,select,button,nav,aside,form,'
    'footer,object,embed,video,audio,[hidden],[aria-hidden=true]',
  )) {
    e.remove();
  }

  // The text, where the site names it; else where the most of it stands.
  dom.Element? best;
  for (final s in _bodies) {
    final l = [
      for (final e in body.querySelectorAll(s))
        if (e.text.trim().length >= 40) e,
    ];
    if (l.isEmpty) continue;
    l.sort((a, b) => b.text.length.compareTo(a.text.length));
    best = l.first;
    break;
  }

  // What the author says around it goes apart.
  final notes = <String>[];
  final all = math.max(1, body.text.trim().length);
  bool has(dom.Element e, dom.Element? x) {
    for (dom.Node? n = x; n != null; n = n.parent) {
      if (n == e) return true;
    }
    return false;
  }

  void aside(dom.Element e) {
    if (e.parent == null || has(e, best)) return;
    final t = _Text();
    _html(e, t, headings: false);
    final l = squeeze('$t').$1
        .split('\n')
        .where((l) => !_noteHead.hasMatch(l.replaceAll('*', '').trim()))
        .join('\n')
        .trim();
    if (l.isNotEmpty && !notes.contains(l)) notes.add(l);
    e.remove();
  }

  for (final e in body.querySelectorAll('[class],[id]')) {
    if (_noteRe.hasMatch('${e.className} ${e.id}') &&
        (best != null || e.text.trim().length < all * 0.5)) {
      aside(e);
    }
  }
  for (final e in body.querySelectorAll(
    'h1,h2,h3,h4,h5,h6,b,strong,div,span,p,summary,dt',
  )) {
    if (e.parent == null || !_noteHead.hasMatch(_line(e.text))) continue;
    final up = e.parent!;
    final more = up.text.trim().length - e.text.trim().length;
    if (up != body && more > 0 && more < all * 0.4 && !has(up, best)) {
      aside(up);
    } else if (e.nextElementSibling case final n?
        when n.text.trim().length < all * 0.4 && !has(n, best)) {
      aside(n);
      e.remove();
    } else {
      e.remove();
    }
  }
  out.notes = notes.join('\n\n');

  if (best == null) {
    for (final e in body.querySelectorAll('[class],[id]')) {
      if (_aside.hasMatch('${e.className} ${e.id}') &&
          e.text.trim().length < all * 0.4) {
        e.remove();
      }
    }
    final l = _mostText(body);
    // Words of links are a list and not a story.
    final links = l
        .querySelectorAll('a')
        .fold(0, (n, a) => n + _line(a.text).length);
    if (_line(l.text).length >= 400 && links * 3 < _line(l.text).length) {
      best = l;
    }
  }

  // The last heading over the text that names something of its own.
  final name = _plain(out.title), heads = <String>[];
  var met = false;
  void look(dom.Node n) {
    if (met) return;
    if (n == best) {
      met = true;
      return;
    }
    if (n is! dom.Element) return;
    final h =
        RegExp(r'^h[1-6]$').hasMatch(n.localName!) ||
        RegExp(
          r'(?:part|chapter|глав)\w*[-_]?(?:title|name|head)|'
          r'title[-_]?(?:part|chapter)',
          caseSensitive: false,
        ).hasMatch(n.className);
    if (h && !has(n, best)) {
      final t = _line(n.text);
      if (t.isNotEmpty &&
          t.length <= 140 &&
          !_otherHead.hasMatch(t) &&
          _plain(t) != name &&
          t != h1) {
        heads.add(t);
      }
      return;
    }
    n.nodes.forEach(look);
  }

  if (best != null) look(body);
  // A list of the parts over the text names them all.
  final listed = {for (final p in out.parts) _plain(p.title)};
  final mine = out.parts.where((p) => _sameUrl(p.url, url)).firstOrNull;
  final over = [
    for (final h in heads)
      if (mine != null && _plain(h) == _plain(mine.title) ||
          !listed.contains(_plain(h)))
        h,
  ];
  out.part =
      over.where(isPartHeading).lastOrNull ??
      over.where((h) => _bareName.hasMatch(h)).lastOrNull ??
      (best == null ? '' : over.lastOrNull ?? '');
  if (mine != null && mine.title.isNotEmpty) {
    if (out.part.isEmpty || !_plain(out.part).contains(_plain(mine.title))) {
      out.part = mine.title;
    }
  }
  final at = best;
  if (at == null) return out;
  out.shut = _noCopy(at);

  for (final h in at.querySelectorAll('.landmark,h2,h3,h4')) {
    if (RegExp(
      r'^(?:chapter|work) text:?$',
      caseSensitive: false,
    ).hasMatch(_line(h.text))) {
      h.remove();
    }
  }
  // What was put between the lines.
  for (final e in at.querySelectorAll('[class],[id]')) {
    if (_adRe.hasMatch('${e.className} ${e.id}') &&
        e.text.trim().length < at.text.trim().length * 0.3) {
      e.remove();
    }
  }
  _cleanInside(at, url);
  _ownLines(at);
  final t = _Text(book: out.title);
  _html(
    at,
    t,
    headings: false,
    image: (src) {
      final u = _place(url, src);
      if (u.isEmpty ||
          out.pics.length > 300 ||
          out.pics.containsValue(u) ||
          RegExp(
            r'emoji|smil|icon|avatar|counter|pixel|blank|spacer|logo|'
            r'/ads?/|banner|\.svg',
            caseSensitive: false,
          ).hasMatch(u)) {
        return '';
      }
      final ch = String.fromCharCode(0xE000 + out.pics.length);
      out.pics[ch] = u;
      return ch;
    },
  );
  var lines = squeeze('$t').$1
      .split('\n')
      .where((l) => !_adLine.hasMatch(l.replaceAll('*', '').trim()))
      .toList();
  // The part is named once more by its first line.
  for (var k = 0; k < 2; k++) {
    final i = lines.indexWhere((l) => l.trim().isNotEmpty);
    if (i < 0) break;
    final l = lines[i].replaceFirst(RegExp(r'^#+\s*'), '');
    final bare = _line(l.replaceAll('*', ''));
    final said = _plain(bare), called = _plain(out.part);
    if (said.isEmpty) break;
    if (said == called || said == name && lines.length > i + 1) {
      lines = lines.sublist(i + 1);
    } else if (isPartHeading(bare) &&
        // «Часть 2 пути мы прошли молча.» is a sentence.
        !(bare.length > 30 && RegExp(r'[.,;…]$').hasMatch(bare)) &&
        (_bareName.hasMatch(out.part) || said.contains(called))) {
      out.part = bare;
      lines = lines.sublist(i + 1);
    } else {
      break;
    }
  }
  out.text = lines.join('\n').trim();
  return out;
}

final _promoRe = RegExp(
  r'^(?:промо|реклама|рекомендуем|читайте также|promo|ads?|sponsored)[:.]?$',
  caseSensitive: false,
);
final _albumRe = RegExp(
  r'img|image|pic|photo|ibb\.|postim|art|pixiv|tumblr|pinterest|pin\.it|vk\.|'
  r'twitter|twimg|telegra|radikal|flickr|drive\.|disk\.',
  caseSensitive: false,
);
final _pictureRe = RegExp(
  r'\.(?:jpe?g|png|webp|gif|avif)$',
  caseSensitive: false,
);

/// Takes out what the site has put between the lines of [at]: cards of other
/// stories («Промо»), banners. Drawings the author gives by a link stay.
void _cleanInside(dom.Element at, String url) {
  final host = Uri.tryParse(url)?.host ?? '';

  /// The whole card [e] is a part of, as long as no line of the story is in.
  void card(dom.Element e) {
    var x = e;
    while (x.parent != null &&
        x.parent != at &&
        _line(x.parent!.text).length < 260 &&
        x.parent!.querySelectorAll('p,br').length < 2) {
      x = x.parent!;
    }
    if (x != at) x.remove();
  }

  bool inside(dom.Element e) {
    for (dom.Node? n = e; n != null; n = n.parentNode) {
      if (n == at) return true;
    }
    return false;
  }

  for (final e in at.querySelectorAll('div,span,a,p,b,h2,h3,h4,h5,small')) {
    if (inside(e) && e.children.isEmpty && _promoRe.hasMatch(_line(e.text))) {
      card(e);
    }
  }
  for (final a in at.querySelectorAll('a[href]')) {
    if (!inside(a)) continue;
    final u = _place(url, a.attributes['href']!);
    final h = Uri.tryParse(u)?.host ?? '';
    final file = _pictureRe.hasMatch(u.split('?').first);
    final shows = a.querySelector('img,picture') != null;
    if (shows && !file && h.isNotEmpty) {
      // Another story of this site, or a shop.
      if (h == host || !_albumRe.hasMatch(h)) card(a);
      continue;
    }
    if (shows || h.isEmpty) continue;
    if (file) {
      // «Арт: вот он» is the drawing itself.
      a.parentNode!.insertBefore(
        dom.Element.tag('img')..attributes['src'] = u,
        a.nextElementSibling ?? a,
      );
      if (_line(a.text).startsWith('http')) a.remove();
    } else if (h != host && !_line(a.text).contains('http')) {
      a.append(dom.Text(' ($u)'));
    }
  }
}

/// The name of part [at] (from 0) as the reader will see it: «1» is «Часть
/// 1», a name of its own stays as the author wrote it.
String taleName(String said, int at) {
  final t = _line(said);
  if (t.isEmpty) return 'Часть ${at + 1}';
  final n = RegExp(r'^(?:№\s*)?(\d{1,4})[.:)]?$').firstMatch(t);
  return n == null
      ? t.replaceFirst(RegExp(r'(?<=\d)[.:]$'), '')
      : 'Часть ${n[1]}';
}

/// A whole work put together: [parts] with their names.
/// [notes]: what the author says stands at the end of each part.
Book bookOfTale(
  PageTale work,
  List<(String, PageTale)> parts, {
  bool notes = false,
  Map<String, Uint8List> pictures = const {},
  String source = '',
}) {
  final pics = <String, Uint8List>{};
  final found = <FoundPart>[];
  for (final (name, t) in parts) {
    var text = t.text;
    // Each page counts its pictures from the first.
    text = text.replaceAllMapped(RegExp('[\uE000-\uF8FF]'), (m) {
      final b = pictures[t.pics[m[0]!] ?? ''];
      if (b == null) return '';
      final ch = String.fromCharCode(0xE000 + pics.length);
      if (pics.length > 4000) return '';
      pics[ch] = b;
      return ch;
    });
    text = squeeze(text).$1.trim();
    if (notes && t.notes.isNotEmpty) {
      text = '$text\n\n***\n\n**Примечания автора**\n${t.notes}';
    }
    found.add(FoundPart(name, text));
  }
  final b = Book(
    title: work.title,
    author: work.author,
    about: work.about,
    pics: pics,
    source: source,
  );
  if (found.length == 1) {
    final one = found.single;
    final inside = findParts(one.text);
    b.text = one.text;
    // The only part that is a whole story: «Часть 1» says nothing.
    b.parts = inside.length > 1
        ? inside
        : [FoundPart(_bareName.hasMatch(one.title) ? '' : one.title, one.text)];
  } else {
    b
      ..parts = [
        for (final f in found)
          FoundPart(
            f.title,
            f.text.replaceAllMapped(
              RegExp(r'^#+\s+(.+)$', multiLine: true),
              (m) => '**${m[1]}**',
            ),
          ),
      ]
      ..text = [for (final f in found) '# ${f.title}\n${f.text}'].join('\n\n');
  }
  return b;
}

/// [readTale] for what came by the line, letters of any kind.
PageTale readTaleBytes(Uint8List b, String url) =>
    readTale(_decode(b, ''), url);

/// The page of the whole work a part at [url] is of, '' = this is it.
String workOf(String url) {
  final u = Uri.tryParse(url);
  final s = _steps(url);
  if (u == null || s.length < 2 || !RegExp(r'\d').hasMatch(s.last)) return '';
  s.removeLast();
  if (const {'chapters', 'chapter', 'part', 'parts'}.contains(s.last)) {
    s.removeLast();
  }
  if (s.isEmpty || !RegExp(r'\d').hasMatch(s.last) && s.length < 2) return '';
  return Uri(scheme: u.scheme, host: u.host, pathSegments: s).toString();
}

bool samePage(String a, String b) => _sameUrl(a, b);

/// «1. Chapter 1», «Часть 2»: nothing but a number.
bool isBareName(String s) => _bareName.hasMatch(s.trim());

/// What [pageTextScript] gave.
({PageTale? tale, bool shut, int size})? pageTextSaid(
  Object? said,
  String url,
) {
  Object? j = said;
  try {
    for (var i = 0; i < 3 && j is String; i++) {
      j = jsonDecode(j);
    }
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final h = j['html'];
  return (
    tale: h is String ? readTale(h, url) : null,
    shut: j['shut'] == true,
    size: (j['size'] as num?)?.toInt() ?? 0,
  );
}

/// The page as it stands now, and whether it lets its words be copied; only
/// how much text there is without [whole].
String pageTextScript({bool whole = true}) =>
    '(function(){ /*page text*/ var whole = $whole;\n$_pageText';

const _pageText = r'''
  var by = new Map(), big = null, most = 0;
  Array.prototype.forEach.call(document.querySelectorAll('p,div,article,section,td'), function(e){
    var n = 0;
    Array.prototype.forEach.call(e.childNodes, function(c){
      if (c.nodeType === 3) n += c.data.trim().length;
    });
    if (e.tagName === 'P') { n = e.textContent.trim().length; e = e.parentElement }
    if (!e || n < 25) return;
    n += by.get(e) || 0; by.set(e, n);
    if (n > most) { most = n; big = e }
  });
  if (!whole) return JSON.stringify({size: most});
  var shut = false;
  if (big) {
    var s = getComputedStyle(big);
    shut = (s.webkitUserSelect || s.userSelect) === 'none';
    try {
      var e = new ClipboardEvent('copy', {bubbles: true, cancelable: true, clipboardData: new DataTransfer()});
      big.dispatchEvent(e);
      if (e.defaultPrevented && !(e.clipboardData && e.clipboardData.getData('text/plain'))) shut = true;
      if (!big.dispatchEvent(new Event('selectstart', {bubbles: true, cancelable: true}))) shut = true;
    } catch(x) {}
  }
  var d = document.documentElement.cloneNode(true);
  Array.prototype.forEach.call(d.querySelectorAll('script:not([type="application/ld+json"]),style,svg,iframe,noscript'), function(e){ e.remove() });
  return JSON.stringify({size: most, shut: shut, html: d.outerHTML.slice(0, 6e6)});
})()
''';
