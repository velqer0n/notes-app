/// What the page of a comic says of it: who made it, its genres, what it is
/// about, its cover.
library;

import 'dart:convert';

import 'models.dart';

/// Reads the page that is open.
const aboutScript = r'''
(function(){ /*about*/
  function clean(s){ return (s || '').replace(/[ \t\u00a0]+/g, ' ').replace(/\s*\n\s*/g, '\n').trim() }
  function one(s){ return clean(s).replace(/\s+/g, ' ') }
  function abs(u){ try { return new URL(u, location.href).href } catch(e) { return '' } }
  function meta(n){ var m = document.querySelector('meta[property="' + n + '"],meta[name="' + n + '"]'); return m ? m.content : '' }
  function alien(e){ return !!e.closest('[id*=comment i],[class*=comment i],[class*=review i],[class*=related i],[class*=similar i],[class*=chapter i],header,footer,nav,aside') }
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
    if (++n > 8000 || e.childElementCount > 40) return;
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
  function item(q){ var l = Array.prototype.filter.call(document.querySelectorAll(q), function(e){ return !alien(e) }); return l }
  if (!out.genres) put('genres', item('[itemprop=genre]').map(function(e){ return one(e.content || e.textContent) }).filter(Boolean));
  if (!out.author) put('author', item('[itemprop=author]').map(function(e){ return one(e.content || e.textContent) }).filter(function(x){ return x && x.length < 80 }));
  if (!out.about) {
    var best = '';
    item('[itemprop=description],[class*=descr i],[id*=descr i],[class*=synopsis i],[class*=summary i],[class*=annotation i]').forEach(function(e){
      var t = e.tagName === 'META' ? e.content : clean(e.innerText);
      if (t && t.length > best.length && t.length < 5000 && e.querySelectorAll('a').length < 12) best = t;
    });
    var m = clean(meta('og:description') || meta('description'));
    if (best.length <= 60) {
      // Nothing is called a description: the longest telling on the page.
      var tale = '';
      item('div,section,article,p').forEach(function(e){
        if (e.childElementCount > 30 || e.closest('[class*=comm i],[id*=comm i],[class*=rev i],form,button')) return;
        var l = e.textContent.length;
        if (l < 150 || l > 6000 || l <= tale.length || e.querySelector('h1,img,input,button,form,select,ul,table,script,style')) return;
        if (e.querySelectorAll('a').length > 3) return;
        var t = clean(e.innerText);
        if (t.length > 150 && /[.!?…»]/.test(t)) tale = t;
      });
      if (tale.length > m.length || tale.length > 300) best = tale;
    }
    out.about = best.length > 60 ? best : m;
  }
  out.about = (out.about || '').replace(/\n?(читать далее|показать (ещё|еще|полностью|больше)|развернуть|свернуть|read more|show more)\s*$/i, '').trim().slice(0, 5000);
  // The cover: what the site itself gives for a link, or the poster.
  var pic = '', wide = 0;
  item('img').forEach(function(i){
    var w = i.naturalWidth, h = i.naturalHeight, c = [i.className, i.id, i.parentElement && i.parentElement.className, i.parentElement && i.parentElement.parentElement && i.parentElement.parentElement.className].join(' ');
    if (!/poster|cover|облож|thumb|picture/i.test(c) && i.getAttribute('itemprop') !== 'image') return;
    if (w < 120 || h < w * 1.1 || h > w * 2.2) return;
    if (!pic) { pic = abs(i.getAttribute('data-src') || i.currentSrc || i.src); wide = w }
  });
  var og = meta('og:image') || meta('twitter:image');
  out.cover = pic || (og && !/logo|favicon|default|placeholder|share/i.test(og) ? abs(og) : '');
  var h1 = document.querySelector('h1');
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
  out.title = one((h1 && h1.innerText) || meta('og:title') || document.title).slice(0, 200);
  return JSON.stringify(out);
})()
''';

/// The fields of a title that a site tells of, and how they are called here.
const webAboutNames = {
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
    return d.isEmpty ? null : WebAbout(d, address);
  }

  static final _nothing = RegExp(
    r'^(нет|неизвестно|не указан[оаы]?|n/?a|unknown|none|-+|—)$',
    caseSensitive: false,
  );

  /// What [n] has there now, '' = nothing.
  static String now(Node n, String key) => switch (key) {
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
      if (k == 'about') {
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
