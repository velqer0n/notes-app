/// What the page of a comic says of it: who made it, its genres, what it is
/// about, its cover.
library;

import 'dart:convert';

import 'manga.dart';
import 'models.dart';

/// Reads the page that is open.
const aboutScript = r'''
(function(){ /*about*/
  function clean(s){ return (s || '').replace(/[ \t\u00a0]+/g, ' ').replace(/\s*\n\s*/g, '\n').trim() }
  function one(s){ return clean(s).replace(/\s+/g, ' ') }
  function abs(u){ try { return new URL(u, location.href).href } catch(e) { return '' } }
  function meta(n){ var m = document.querySelector('meta[property="' + n + '"],meta[name="' + n + '"]'); return m ? m.content : '' }
  function seen(e){ return e.getClientRects().length > 0 }
  // The name of the comic, not the one of the site.
  var heads = Array.prototype.filter.call(document.querySelectorAll('h1'), function(h){ return one(h.textContent) && !h.querySelector('a[href="/"]') && !h.closest('a[href="/"]') });
  var h1 = heads.filter(seen)[0] || heads[0] || null;
  var others = '[id*=comment i],[class*=comment i],[class*=review i],[class*=related i],[class*=similar i],[class*=chapter i],[class*=recom i]';
  var talk = '[class*=chat i],[id*=chat i],[class*=modal i],[class*=popup i],[class*=tooltip i],[class*=help i],[class*=faq i],[role=dialog],dialog';
  // Lies in what is not about the comic: a block that holds its name is.
  function inside(e, q, but){
    for (var x = e.closest(q); x; x = x.parentElement && x.parentElement.closest(q)) {
      if (!(h1 && x.contains(h1)) && !(but && but(x))) return true;
    }
    return false;
  }
  // A card of facts may be made of anything: a header, a column at the side.
  function facts(x){
    if (x.__facts === undefined) {
      var t = x.textContent, c = 0;
      if (t.length < 20000) ['автор', 'художник', 'год', 'издател', 'статус', 'жанр', 'перевод', 'author', 'artist', 'status', 'year', 'genre'].forEach(function(w){ if (new RegExp('(^|[^а-яёa-z])' + w + '[а-яёa-z]{0,4}\\s*[:：]', 'i').test(t)) c++ });
      x.__facts = c > 1;
    }
    return x.__facts;
  }
  function alien(e){ return inside(e, others + ',' + talk) || inside(e, 'header,footer,nav,aside', facts) }
  // Hangs over the page: a chat, a hint.
  function floats(e){
    for (var x = e; x && x !== document.body; x = x.parentElement) {
      if (h1 && x.contains(h1)) return false;
      if (getComputedStyle(x).position === 'fixed') return true;
    }
    return false;
  }
  var out = {}, W = {
    author: /^(автор(ы|\(ы\))?( манги| комикса| оригинала)?|сценарист|сюжет|авторы? и художники?|author(s|\(s\))?|story|writer)$/i,
    artists: /^(художник(и|\(и\))?|рисовка|иллюстратор|artist(s|\(s\))?|art)$/i,
    translators: /^(перевод(чик(и|\(и\))?)?|команда|команда переводчиков|перевели|переводчики?|translator(s|\(s\))?|scanlator)$/i,
    genres: /^(жанр(ы|\(ы\))?|категори[ия]|genre(s|\(s\))?)$/i,
    tags: /^(теги|метки|тэги|tags?)$/i,
    aliases: /^(другие названия|другое название|альтернативн(ые|ое) названи[ея]|оригинальное название|оригинал|также известн[оа] как|alternative( names?| titles?)?|alt names?|other names?)$/i,
    year: /^(год( выпуска| релиза| выхода)?|дата (выхода|выпуска|релиза)|выпуск начат|released?|year)$/i,
    release: /^(статус( тайтла| манги| выпуска| комикса| оригинала)?|выпуск|status)$/i,
    publisher: /^(издател(ь|и|ьство)|publisher)$/i,
    kind: /^(тип|вид|формат|type)$/i,
    about: /^(описание|аннотация|сюжет|о чём|synopsis|description|summary)$/i
  };
  function label(s){ s = one(s).replace(/\s*[:：]\s*$/, ''); if (!s || s.length > 30) return ''; for (var k in W) if (W[k].test(s)) return k; return '' }
  function values(e, skip){
    var l = Array.prototype.map.call(e.querySelectorAll('a'), function(a){ return one(a.innerText || a.textContent) }).filter(function(x){ return x && x.length < 80 && !/^(ещё|еще|все|показать|more|\+\d*|…|\.\.\.)$/i.test(x) });
    if (l.length) return l;
    var t = one(e.innerText || e.textContent);
    if (skip) t = t.slice(skip.length).replace(/^\s*[:：]?\s*/, '');
    return t && t.length < 400 ? [t] : [];
  }
  function put(k, l){ if (!out[k] && l.length) out[k] = l }
  // Names stand each on its own line, in what may be folded.
  function lines(e, skip){
    var c = e.cloneNode(true);
    Array.prototype.forEach.call(c.querySelectorAll('br,li,div,p,summary'), function(x){ x.parentNode.insertBefore(document.createTextNode('\n'), x.nextSibling) });
    return c.textContent.split(/\n|\s\/\s|;/).map(one).filter(function(x){ return x && x.length < 120 && !label(x) && x !== skip });
  }

  Array.prototype.forEach.call(document.querySelectorAll('script[type="application/ld+json"]'), function(s){
    try { var j = JSON.parse(s.textContent) } catch(e) { return }
    (Array.isArray(j) ? j : j['@graph'] || [j]).forEach(function(o){
      if (!o || !/Book|Comic|CreativeWork|Product|Article/i.test('' + o['@type'])) return;
      function names(x){ return (Array.isArray(x) ? x : x ? [x] : []).map(function(y){ return one(typeof y === 'string' ? y : y.name) }).filter(Boolean) }
      if (o.author && !/Article/i.test(o['@type'])) put('author', names(o.author));
      if (o.genre) put('genres', names(o.genre));
      if (o.alternateName) put('aliases', names(o.alternateName));
    });
  });
  var n = 0;
  Array.prototype.forEach.call(document.querySelectorAll('dt,th,td,b,strong,span,div,li,p,h2,h3,h4,label,summary'), function(e){
    if (++n > 30000 || e.childElementCount > 40) return;
    var t = e.textContent;
    if (t.length > 4000) return;
    var s = one(t), k = label(s);
    if (k && !out[k]) {
      // The name alone: what it names stands after it, or around it.
      if (alien(e)) return;
      for (var x = e, i = 0; x && i < 3; x = x.parentElement, i++) {
        var y = x.nextElementSibling;
        if (y && one(y.textContent) && !label(y.textContent)) {
          if (k === 'about') { var a = clean(y.innerText); if (a.length > 40) out.about = a; return }
          if (k === 'aliases') return put(k, lines(y, s));
          return put(k, values(y));
        }
        // «<b>Автор:</b> Кто-то»
        var p = x.parentElement, w = p && one(p.textContent);
        if (w && w.length > s.length && w.indexOf(s) === 0) {
          var l = k === 'aliases' ? lines(p, s) : values(p, s);
          if (k === 'about') { if (w.length > 60) out.about = clean(p.innerText).slice(s.length).replace(/^[\s:]+/, ''); return }
          if (l.length && w.length < 500) return put(k, l);
        }
      }
      return;
    }
    // «Автор: Кто-то» in one.
    var m = /^([^:：]{3,30})[:：]\s*(.+)$/.exec(s);
    if (m && s.length < 500 && (k = label(m[1])) && k !== 'about' && !out[k] && !alien(e)) {
      var more = 0;
      Object.keys(W).forEach(function(q){ if (new RegExp(W[q].source.slice(1, -1) + '\\s*[:：]', 'i').test(m[2])) more++ });
      if (!more) put(k, values(e, m[1]));
    }
  });
  // As it is read: «Автор:» and under it who, whatever it is made of.
  var rows = clean(document.body.innerText).split('\n').slice(0, 4000);
  rows.forEach(function(x, i){
    var m = /^([^:：]{3,30})[:：]\s*(.*)$/.exec(x), k = m && label(m[1]);
    if (!k || k === 'about' || out[k]) return;
    var y = one(m[2]) || one(rows[i + 1]);
    if (y && y.length < 200 && !/[:：]$/.test(y) && !label(y)) out[k] = [y];
  });
  function item(q){ var l = Array.prototype.filter.call(document.querySelectorAll(q), function(e){ return !alien(e) }); return l }
  if (!out.genres) put('genres', item('[itemprop=genre]').map(function(e){ return one(e.content || e.textContent) }).filter(Boolean));
  if (!out.author) put('author', item('[itemprop=author]').map(function(e){ return one(e.content || e.textContent) }).filter(function(x){ return x && x.length < 80 }));
  if (!out.about) {
    var best = '';
    item('[itemprop=description],[class*=descr i],[id*=descr i],[class*=synopsis i],[class*=summary i],[class*=annotation i]').forEach(function(e){
      var t = e.tagName === 'META' ? e.content : clean(e.innerText);
      if (e.tagName !== 'META' && floats(e)) return;
      if (t && t.length > best.length && t.length < 5000 && e.querySelectorAll('a').length < 12) best = t;
    });
    var m = clean(meta('og:description') || meta('description'));
    if (best.length <= 60) {
      // Nothing is called a description: the longest telling that is seen.
      var tale = '', most = 0, like = m.slice(0, 40);
      item('div,section,article,p').forEach(function(e){
        if (e.childElementCount > 40 || inside(e, '[class*=comm i],[id*=comm i],[class^=rev i],[class*="-rev" i],form,button')) return;
        var l = e.textContent.length;
        if (l < 80 || l > 8000 || e.querySelector('h1,input,button,form,select,ul,table')) return;
        if (e.querySelectorAll('a').length > 3 || !seen(e)) return;
        var t = clean(e.innerText);
        if (t.length < 80 || !/[.!?…»]/.test(t) || floats(e)) return;
        var w = Math.min(t.length, 1500) + (/text|story|about|annot|desc/i.test(e.className) ? 400 : 0);
        if (like.length > 30 && t.indexOf(like) >= 0) w += 3000;
        if (w > most) { most = w; tale = t }
      });
      if (tale.length > m.length || tale.length > 300 || /читать|онлайн|скачать|read online/i.test(m) && tale) best = tale;
    }
    out.about = best.length > 60 ? best : m;
  }
  out.about = (out.about || '').replace(/\n?(читать далее|показать (ещё|еще|полностью|больше)|развернуть|свернуть|read more|show more)\s*$/i, '').trim().slice(0, 5000);
  // The cover: what the site itself gives for a link, or the poster.
  var pics = [], strange = [];
  function here(i){
    // A picture that leads to another page of the site is of another comic.
    var a = i.closest('a[href]');
    if (!a) return true;
    var u = abs(a.getAttribute('href')).split('#')[0], me = location.href.split('#')[0];
    return !/^http/.test(u) || u === me || /\.(jpe?g|png|webp|avif|gif)([?]|$)/i.test(u) || u.indexOf(me.replace(/\.html?$/, '')) === 0;
  }
  Array.prototype.forEach.call(document.querySelectorAll('img'), function(i){
    var c = [i.className, i.id, i.parentElement && i.parentElement.className, i.parentElement && i.parentElement.parentElement && i.parentElement.parentElement.className].join(' ');
    if (!/poster|cover|облож|thumb|picture/i.test(c) && i.getAttribute('itemprop') !== 'image') return;
    if (/logo|avatar/i.test(c) || inside(i, others + ',' + talk + ',footer,nav')) return;
    var r = i.getBoundingClientRect(), w = i.naturalWidth, h = i.naturalHeight;
    // Not come yet: by the place kept for it.
    if (w < 120) { w = r.width; h = r.height }
    if (w < 100 || h < w * 1.1 || h > w * 2.2) return;
    var u = abs(i.getAttribute('data-src') || i.getAttribute('data-original') || i.getAttribute('data-lazy-src') || i.currentSrc || i.src);
    if (u) (here(i) ? pics : strange).push({u: u, s: (r.width || 1) * (r.height || 1)});
  });
  pics.sort(function(a, b){ return b.s - a.s });
  var og = meta('og:image') || meta('twitter:image');
  out.cover = pics.length ? pics[0].u : og && !/logo|favicon|default|placeholder|share/i.test(og) ? abs(og) : strange.length === 1 ? strange[0].u : '';
  // The name as it was at home stands under the name.
  var under = h1 && (h1.nextElementSibling || (h1.parentElement && h1.parentElement.nextElementSibling));
  var home = under && /^(h2|h3|div|span|p)$/i.test(under.tagName) && !under.querySelector('a,img,button,div') ? one(under.textContent) : '';
  if (home && home.length < 100 && !label(home) && /[а-яё]/i.test(h1.textContent) && !/[а-яё]/i.test(home) && /[^\x00-\x40]/.test(home)) {
    out.aliases = [home].concat((out.aliases || []).filter(function(x){ return x !== home }));
  }
  if (!out.kind) {
    Array.prototype.forEach.call(document.querySelectorAll('[class*=crumb i],[class*=speedbar i],[id*=speedbar i]'), function(e){
      var w = /(^|[^а-яё])(манхва|манга|ранобэ)(?![а-яё])/i.exec(one(e.innerText || e.textContent));
      if (w && !out.kind) out.kind = [w[2]];
    });
  }
  out.title = one((h1 && (h1.innerText || h1.textContent)) || meta('og:title') || document.title).slice(0, 200);
  return JSON.stringify(out);
})()
''';

/// How the page is built, without what is written on it by people: for
/// finding out why something of it was not taken.
const pageBuildScript = r'''
(function(){ /*build*/
  var out = [location.hostname + location.pathname], n = 0;
  function own(e){ var s = ''; Array.prototype.forEach.call(e.childNodes, function(c){ if (c.nodeType === 3) s += c.data }); return s.replace(/\s+/g, ' ').trim() }
  function go(e, d){
    if (n > 2500 || d > 24 || /^(script|style|svg|noscript|path|iframe|input|textarea)$/i.test(e.tagName)) return;
    var c = (e.id || '') + ' ' + (typeof e.className === 'string' ? e.className : '');
    if (/comm|chat|user|login|profile|avatar/i.test(c) && e.tagName !== 'BODY' && !e.querySelector('h1')) { out.push(' '.repeat(d) + e.tagName + ' [' + c.trim().slice(0, 60) + '] …'); return }
    n++;
    var t = own(e), s = ' '.repeat(d) + e.tagName + (c.trim() ? ' [' + c.trim().slice(0, 80) + ']' : '') + (e.getClientRects().length ? '' : ' скрыто');
    if (e.tagName === 'IMG') s += ' ' + e.naturalWidth + 'x' + e.naturalHeight + (e.closest('a') ? ' в ссылке' : '') + (e.getAttribute('data-src') ? ' data-src' : '');
    if (t) s += ' «' + t.slice(0, 40) + '» ' + t.length;
    out.push(s);
    var k = e.children, m = Math.min(k.length, 12);
    for (var i = 0; i < m; i++) go(k[i], d + 1);
    if (k.length > m) out.push(' '.repeat(d + 1) + '…ещё ' + (k.length - m));
  }
  go(document.body, 0);
  return out.join('\n');
})()
''';

/// The fields of a title that a site tells of, and how they are called here.
const webAboutNames = {
  'title': 'Название',
  'cover': 'Обложка',
  'author': 'Автор',
  'artists': 'Художник',
  'translators': 'Перевод',
  'publisher': 'Издатель',
  'kind': 'Тип',
  'genres': 'Жанры',
  'about': 'Описание',
  'year': 'Год',
  'release': 'Выпуск',
  'aliases': 'Другие названия',
  'tags': 'Теги',
};
const _lists = {'artists', 'translators', 'genres', 'aliases', 'tags'};

/// Among the keys to take: the description stands in place of the text that
/// was there, not after it.
const webAboutInstead = 'instead';

class WebAbout {
  /// By the names of [webAboutNames]: words, or a list of them.
  final Map<String, Object> data;
  final String address;
  const WebAbout(this.data, this.address);
  bool get isEmpty => data.isEmpty;
  String get cover => '${data['cover'] ?? ''}';

  /// [key] as it is shown.
  String words(String key) => switch (data[key]) {
    final List l => l.join(', '),
    final x? => '$x',
    _ => '',
  };

  /// Null = the page said nothing.
  static WebAbout? of(Object? said, String address) {
    Object? j = said;
    for (var i = 0; i < 2 && j is String; i++) {
      try {
        j = jsonDecode(j);
      } catch (_) {
        return null;
      }
    }
    if (j is! Map) return null;
    List<String> list(Object? x) {
      final seen = <String>{}, out = <String>[];
      for (final y in x is List ? x : [?x]) {
        for (final z in '$y'.split(RegExp(r'\s*[,;]\s*'))) {
          final w = z.trim().replaceAll(RegExp(r'^#|\.$'), '');
          if (w.isEmpty || w.length > 80 || !seen.add(w.toLowerCase())) {
            continue;
          }
          if (_nothing.hasMatch(w)) continue;
          out.add(w);
        }
      }
      return out;
    }

    String big(String s) =>
        s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();
    final d = <String, Object>{};
    final title = comicNameOf('${j['title'] ?? ''}');
    if (title.isNotEmpty) d['title'] = title;
    for (final k in webAboutNames.keys) {
      final l = list(j[k]);
      if (_lists.contains(k) && l.isNotEmpty) {
        d[k] = k == 'genres'
            ? [for (final x in l) big(x)]
            : l.take(40).toList();
      }
    }
    final who = list(j['author']);
    if (who.isNotEmpty) d['author'] = who.take(3).join(', ');
    // The same person twice says nothing new.
    if (d['artists'] case final List l when l.join(', ') == d['author']) {
      d.remove('artists');
    }
    final by = list(j['publisher']).take(2).join(', ');
    if (by.isNotEmpty) d['publisher'] = by;
    final kind = big(list(j['kind']).firstOrNull ?? '');
    if (const {'Манга', 'Манхва', 'Ранобэ'}.contains(kind)) d['kind'] = kind;
    final year = RegExp(r'(19|20)\d\d').firstMatch('${j['year'] ?? ''}');
    if (year != null) d['year'] = year[0]!;
    final release = list(j['release']).firstOrNull ?? '';
    if (release.isNotEmpty && release.length < 30) d['release'] = big(release);
    final about = '${j['about'] ?? ''}'.trim();
    if (about.length > 30) d['about'] = about;
    final cover = '${j['cover'] ?? ''}';
    if (cover.startsWith('http')) d['cover'] = cover;
    return d.keys.every((k) => k == 'title') ? null : WebAbout(d, address);
  }

  static final _nothing = RegExp(
    r'^(нет|неизвестно|не указан[оаы]?|n/?a|unknown|none|-+|—)$',
    caseSensitive: false,
  );

  /// What [n] has there now, '' = nothing.
  static String now(Node n, String key) => switch (key) {
    'title' => n.title.trim(),
    'cover' => n.gallery.isEmpty ? '' : 'есть',
    'about' => n.text.trim(),
    'tags' => n.tags.join(', '),
    _ => switch (n.data[key]) {
      final List l => l.join(', '),
      final x? => '$x',
      _ => '',
    },
  };

  /// There is nothing to add to what [n] has.
  bool same(Node n, String key) {
    if (key == 'about') return n.text.contains(words(key));
    if (data[key] case final List l) {
      final had = now(n, key).toLowerCase().split(', ').toSet();
      return l.every((x) => had.contains('$x'.toLowerCase()));
    }
    return key != 'cover' && now(n, key) == words(key);
  }

  /// Puts [keys] but the cover into [n]: lists are added to, a description
  /// goes after the text, the rest is replaced.
  void put(Node n, Set<String> keys) {
    for (final k in keys) {
      final x = data[k];
      if (x == null || k == 'cover' || same(n, k)) continue;
      if (k == 'title') {
        n.title = '$x';
      } else if (k == 'about') {
        final t = n.text.trimRight();
        n.text = t.isEmpty || keys.contains(webAboutInstead)
            ? '$x'
            : '$t\n\n$x';
      } else if (x is List) {
        final had = k == 'tags'
            ? n.tags
            : [for (final y in n.data[k] as List? ?? const []) '$y'];
        final low = {for (final y in had) y.toLowerCase()};
        final all = [
          ...had,
          for (final y in x)
            if (low.add('$y'.toLowerCase())) '$y',
        ];
        k == 'tags' ? n.tags = all : n.data[k] = all;
      } else {
        n.data[k] = x;
      }
    }
  }
}

/// «Кано: глава 2 — читать онлайн» → «Кано».
String comicNameOf(String page) {
  var s = page
      .replaceAll(
        RegExp(
          r'(читать|смотреть|скачать)?\s*(мангу|манга|манхву|манхва|комикс)?\s+'
          r'(онлайн|бесплатно|на русском( языке)?|read online|online)',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceFirst(
        RegExp(
          r'^\s*((читать|мангу|манга|манхву|манхва|комикс)\s+)+',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final c = parseChapterName(s);
  if (c != null && c.title.isNotEmpty) s = c.title;
  return s.replaceAll(RegExp(r'^[\s\-–—|:,.]+|[\s\-–—|:,.]+$'), '');
}
