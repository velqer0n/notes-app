part of 'book_reader.dart';

/// A page taken as an ordinary note: news, a guide, a recipe. Its words and
/// pictures stand in their places; menus, adverts and comments are left out.
class WebArticle {
  String title = '', about = '';

  /// What goes before the first heading has an empty name.
  final List<(String, List<Block>)> parts = [];

  /// Addresses of the pictures, by the id of their blocks.
  final Map<String, String> pics = {};
  bool shut = false;
  WebRecipe? recipe;

  Iterable<Block> get _all => parts.expand((p) => p.$2);
  int get words => countWords(
    plainText(
      [
        for (final b in _all)
          if (b.kind != BlockKind.image) b.text,
      ].join('\n'),
    ),
  );
  bool get isEmpty => words < 20 && pics.length < 3 && recipe == null;
}

/// What sites write beside the page for search engines.
class WebRecipe {
  String title = '', picture = '';
  List<String> ingredients = [], steps = [];
  int prep = 0, cook = 0, servings = 0, kcal = 0;
}

final _moreHead = RegExp(
  r'^(?:читайте (?:также|ещё|еще)|смотрите также|похож|комментари|рекоменд|'
  r'поделит|оцени|теги|метки|подпи|вам (?:может|также)|ещё по теме|'
  r'еще по теме|по теме|другие (?:статьи|рецепты|новости)|популярн|'
  r'related|comments?$|share|you (?:may|might)|more (?:from|like)|'
  r'read (?:more|next)|leave a|subscribe|newsletter|tags?$|sign up)',
  caseSensitive: false,
);

/// A line that stands there for a tap and not for reading.
final _tapLine = RegExp(
  r'^(?:поделиться|скопировать ссылку|распечатать|печать|в избранное|'
  r'сохранить|подписаться|показать (?:ещё|еще|все)|читать далее|'
  r'share|print|save|copy link|read more|show more|jump to recipe)'
  r'(?: рецепт| recipe)?[.…:]?$',
  caseSensitive: false,
);

String _pictureOf(dom.Element e, String url) {
  String largest(String set) {
    var best = '', most = -1.0;
    for (final p in set.split(RegExp(r',\s+'))) {
      final w = p.trim().split(RegExp(r'\s+'));
      final n =
          double.tryParse(
            w.length < 2 ? '' : w[1].replaceAll(RegExp('[wx]'), ''),
          ) ??
          0;
      if (w.first.isNotEmpty && n > most) (best, most) = (w.first, n);
    }
    return best;
  }

  final a = e.attributes;
  final from = [
    // Shown small, the whole one opens by a tap.
    if (e.parent case final p?
        when p.localName == 'a' &&
            _pictureRe.hasMatch((p.attributes['href'] ?? '').split('?').first))
      p.attributes['href']!,
    for (final k in const ['data-srcset', 'srcset'])
      if (a[k] case final s?) largest(s),
    for (final k in const [
      'data-original',
      'data-src',
      'data-lazy-src',
      'data-lazy',
      'src',
    ])
      a[k] ?? '',
  ];
  for (final s in from) {
    if (s.isEmpty || s.startsWith('data:')) continue;
    final u = _place(url, s);
    if (u.isNotEmpty) return u;
  }
  return '';
}

final _noPicture = RegExp(
  r'emoji|smil|icon|avatar|counter|pixel|blank|spacer|placeholder|logo|'
  r'/ads?/|banner|\.svg',
  caseSensitive: false,
);

/// The article of the page at [url].
WebArticle readArticle(String source, String url) {
  final doc = html.parse(source), out = WebArticle();
  String meta(String key) => _line(
    doc
            .querySelector('meta[property="$key"],meta[name="$key"]')
            ?.attributes['content'] ??
        '',
  );
  final h1 = _line(doc.querySelector('h1')?.text ?? '');
  out
    ..recipe = _recipeOf(doc, url)
    ..about = meta('og:description');
  out.title = [
    h1,
    meta('og:title'),
    out.recipe?.title ?? '',
    _line(doc.querySelector('title')?.text ?? ''),
  ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final body = doc.body;
  if (body == null) return out;
  for (final e in body.querySelectorAll(
    'script,style,noscript,iframe,ins,svg,select,button,nav,aside,form,'
    'footer,object,embed,video,audio,[hidden],[aria-hidden=true]',
  )) {
    e.remove();
  }
  final all = math.max(1, body.text.trim().length);
  for (final e in body.querySelectorAll('[class],[id]')) {
    final said = '${e.className} ${e.id}';
    if ((_aside.hasMatch(said) || _adRe.hasMatch(said)) &&
        e.querySelector('h1') == null &&
        e.text.trim().length < all * 0.4) {
      e.remove();
    }
  }
  final at = _articleBody(body);
  out.shut = _noCopy(at);
  // Such a heading taken out alone would leave what is under it.
  for (final h in at.querySelectorAll('h1,h2,h3,h4,h5,h6')) {
    if (_promoRe.hasMatch(_line(h.text))) h.text = 'Related';
  }
  _cleanInside(at, url);

  var bits = <Block>[];
  out.parts.add(('', bits));
  final text = StringBuffer();
  void flush() {
    final t = squeeze('$text').$1.trim();
    text.clear();
    if (t.isNotEmpty) bits.add(Block(text: t));
  }

  void line(String s) {
    final t = s.trim();
    final bare = _line(t.replaceAll('*', ''));
    if (bare.isEmpty || _adLine.hasMatch(bare) || _tapLine.hasMatch(bare)) {
      return;
    }
    text.write('$t\n\n');
  }

  void image(dom.Element e, [String said = '']) {
    final a = e.attributes, u = _pictureOf(e, url);
    bool small(String k) => (int.tryParse(a[k] ?? '') ?? 999) < 90;
    if (u.isEmpty ||
        out.pics.length >= 200 ||
        out.pics.containsValue(u) ||
        small('width') ||
        small('height') ||
        _noPicture.hasMatch(u)) {
      return;
    }
    flush();
    final b = Block(kind: BlockKind.image, text: said);
    bits.add(b);
    out.pics[b.id] = u;
  }

  String inline(dom.Node n) {
    if (n is dom.Text) return n.text.replaceAll(RegExp(r'\s+'), ' ');
    if (n is! dom.Element) return '';
    if (n.localName == 'br') return '\n';
    if (const {'sup', 'img', 'picture'}.contains(n.localName)) return '';
    final s = n.nodes.map(inline).join();
    return switch (n.localName) {
      'i' || 'em' => _wrap(s, '*'),
      'b' || 'strong' => _wrap(s, '**'),
      _ => s,
    };
  }

  // Everything under «Читайте также» up to a heading of the same weight.
  var skip = 9;
  late void Function(dom.Element) walk;
  void list(dom.Element e, int deep) {
    var n = int.tryParse(e.attributes['start'] ?? '') ?? 1;
    for (final li in e.children) {
      if (li.localName != 'li') continue;
      final own = StringBuffer();
      final inner = <dom.Element>[];
      void take(dom.Node x) {
        if (x is dom.Element && const {'ul', 'ol'}.contains(x.localName)) {
          inner.add(x);
        } else if (x is dom.Element &&
            (_blocks.contains(x.localName) ||
                x.querySelector('p,div,ul,ol') != null)) {
          x.nodes.forEach(take);
          own.write(' ');
        } else {
          own.write(inline(x));
        }
      }

      li.nodes.forEach(take);
      final t = '$own'.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty && !_tapLine.hasMatch(t)) {
        text.write(
          '${'  ' * deep}${e.localName == 'ol' ? '${n++}.' : '•'} $t\n',
        );
      }
      li.querySelectorAll('img').forEach(image);
      for (final x in inner) {
        list(x, deep + 1);
      }
    }
    if (deep == 0) text.write('\n');
  }

  void table(dom.Element e) {
    final rows = [
      for (final r in e.querySelectorAll('tr'))
        [
          for (final c in r.children)
            if (c.localName == 'td' || c.localName == 'th') _line(c.text),
        ],
    ].where((r) => r.any((c) => c.isNotEmpty)).toList();
    final wide = rows.fold(0, (a, r) => math.max(a, r.length));
    // Old pages are laid out with tables.
    if (rows.length < 2 ||
        wide < 2 ||
        e.querySelector('table') != null ||
        rows.any((r) => r.any((c) => c.length > 400))) {
      return walk(e);
    }
    e.querySelectorAll('img').forEach(image);
    flush();
    bits.add(
      Block(
        kind: BlockKind.table,
        text: tableText(rows),
        ref: e.querySelector('th') == null ? Block.plainTop : '',
      ),
    );
  }

  walk = (e) {
    final own = StringBuffer();
    void end() {
      for (final l in '$own'.split('\n')) {
        line(l);
      }
      own.clear();
    }

    for (final n in e.nodes) {
      if (n is! dom.Element) {
        if (skip == 9) own.write(inline(n));
        continue;
      }
      final tag = n.localName!;
      final h = RegExp(r'^h([1-6])$').firstMatch(tag);
      if (h != null) {
        end();
        final level = int.parse(h[1]!), t = _line(n.text);
        if (level <= skip) skip = 9;
        if (t.isEmpty || t == out.title) continue;
        if (skip < 9) continue;
        if (_moreHead.hasMatch(t)) {
          skip = level;
        } else if (level <= 2 && t.length <= 120) {
          flush();
          out.parts.add((t, bits = []));
        } else {
          line('# $t');
        }
        continue;
      }
      if (skip < 9) {
        if (n.querySelector('h1,h2,h3,h4,h5,h6') != null) walk(n);
        continue;
      }
      switch (tag) {
        case 'img':
          end();
          image(n);
        case 'figure':
          end();
          final said = _line(n.querySelector('figcaption')?.text ?? '');
          final l = n.querySelectorAll('img');
          for (final (i, x) in l.indexed) {
            image(x, i == l.length - 1 ? said : '');
          }
          if (l.isEmpty) walk(n);
        case 'ul' || 'ol':
          end();
          list(n, 0);
        case 'table':
          end();
          table(n);
        case 'blockquote':
          end();
          flush();
          final t = [
            for (final l in n.nodes.map(inline).join('\n').split('\n'))
              if (l.trim().isNotEmpty) l.trim(),
          ].join('\n');
          if (t.isNotEmpty) bits.add(Block(kind: BlockKind.quote, text: t));
        case 'hr':
          end();
          flush();
          if (bits.isNotEmpty) bits.add(Block(kind: BlockKind.line));
        case _:
          if (_blocks.contains(tag) ||
              n.querySelector('p,div,br,img,h1,h2,h3,h4,ul,ol,table') != null) {
            end();
            walk(n);
          } else {
            own.write(inline(n));
          }
      }
    }
    end();
  };
  walk(at);
  flush();
  for (final (_, l) in out.parts) {
    while (l.isNotEmpty && l.last.kind == BlockKind.line) {
      l.removeLast();
    }
  }
  out.parts.removeWhere((p) => p.$2.isEmpty);
  // The picture over the text stands outside of it.
  final top = _place(url, meta('og:image'));
  if (out.pics.isEmpty && top.isNotEmpty && !_noPicture.hasMatch(top)) {
    final b = Block(kind: BlockKind.image);
    out.pics[b.id] = top;
    if (out.parts.isEmpty || out.parts.first.$1.isNotEmpty) {
      out.parts.insert(0, ('', [b]));
    } else {
      out.parts.first.$2.insert(0, b);
    }
  }
  return out;
}

/// Where the article stands: named by the page, else where the most of the
/// text is, with the neighbours that go on with it.
dom.Element _articleBody(dom.Element body) {
  double links(dom.Element e) =>
      e.querySelectorAll('a').fold(0, (n, a) => n + _line(a.text).length) /
      math.max(1, _line(e.text).length);
  var at = _mostText(body);
  for (dom.Element? e = at; e != null && e != body; e = e.parent) {
    if (e.attributes['itemprop'] == 'articleBody' || e.localName == 'article') {
      return e;
    }
  }
  while (at != body && at.parent != null && at.parent != body) {
    final more = at.parent!.children.any(
      (e) =>
          e != at &&
          (_line(e.text).length >= 120 || e.querySelector('img') != null) &&
          links(e) < 0.3,
    );
    if (!more) break;
    at = at.parent!;
  }
  return at;
}

WebRecipe? _recipeOf(dom.Document doc, String url) {
  String say(Object? v) => switch (v) {
    String s => _line(html.parseFragment(s).text ?? s),
    num n => '$n',
    List l when l.isNotEmpty => say(l.first),
    _ => '',
  };
  Map? find(Object? j, [int deep = 0]) {
    if (deep > 6) return null;
    if (j is List) {
      for (final x in j) {
        if (find(x, deep + 1) case final r?) return r;
      }
    }
    if (j is! Map) return null;
    final t = j['@type'];
    if (t == 'Recipe' || t is List && t.contains('Recipe')) return j;
    return find(j['@graph'], deep + 1) ?? find(j['mainEntity'], deep + 1);
  }

  int minutes(Object? v) {
    final m = RegExp(r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?)?')
        .firstMatch(v is String ? v : '');
    int n(int i) => int.tryParse(m?[i] ?? '') ?? 0;
    return n(1) * 1440 + n(2) * 60 + n(3);
  }

  int number(Object? v) =>
      int.tryParse(RegExp(r'\d+').firstMatch(say(v))?[0] ?? '') ?? 0;
  for (final s in doc.querySelectorAll('script[type="application/ld+json"]')) {
    Map? j;
    try {
      j = find(jsonDecode(s.text));
    } catch (_) {
      continue;
    }
    if (j == null) continue;
    final r = WebRecipe();
    void steps(Object? x) {
      if (x is List) return x.forEach(steps);
      if (x is Map) {
        if (x['itemListElement'] != null) return steps(x['itemListElement']);
        final t = say(x['text'] ?? x['name']);
        if (t.isNotEmpty) r.steps.add(t);
      } else if (x is String) {
        r.steps.addAll(
          x
              .split(RegExp(r'\n|<br\s*/?>|</p>|</li>'))
              .map(say)
              .where((t) => t.isNotEmpty),
        );
      }
    }

    steps(j['recipeInstructions']);
    final l = j['recipeIngredient'] ?? j['ingredients'];
    if (l is List) {
      r.ingredients = [for (final x in l) say(x)]..remove('');
    }
    if (r.steps.isEmpty && r.ingredients.isEmpty) continue;
    final img = j['image'];
    final one = img is List && img.isNotEmpty ? img.first : img;
    r
      ..title = say(j['name'])
      ..picture = _place(url, say(one is Map ? one['url'] : one))
      ..prep = minutes(j['prepTime'])
      ..cook = minutes(j['cookTime'])
      ..servings = number(j['recipeYield'])
      ..kcal = j['nutrition'] is Map ? number(j['nutrition']['calories']) : 0;
    if (r.cook == 0) {
      r.cook = math.max(0, minutes(j['totalTime']) - r.prep);
    }
    return r;
  }
  return null;
}

/// What [pageTextScript] gave, as an article.
WebArticle? articleSaid(Object? said, String url) {
  Object? j = said;
  try {
    for (var i = 0; i < 3 && j is String; i++) {
      j = jsonDecode(j);
    }
  } catch (_) {
    return null;
  }
  if (j is! Map || j['html'] is! String) return null;
  final a = readArticle(j['html'] as String, url);
  if (j['shut'] == true) a.shut = true;
  return a;
}
