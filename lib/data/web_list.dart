/// The chapters of the comic whose chapter is open, as the site itself keeps
/// them: in links and data of the page and of the comic's own page.
library;

import 'dart:convert';

import 'manga.dart';
import 'web_chapters.dart';
import 'web_files.dart';

/// Reads the page and, through the browser, the page of the comic it leads
/// to. Begins at the first call; `done` when all is in.
const chapterListScript = r'''
(function(){ /*chapter list*/
  var here = location.href.split('#')[0], L = window.__nottyL;
  if (L && L.of === here) return JSON.stringify(L);
  L = window.__nottyL = {of: here, done: true, links: []};
  function shape(u){
    u = new URL(u); var l = u.pathname.split('/').filter(Boolean), last = l.pop() || '';
    return u.host + '/' + l.join('/').replace(/\d+/g, '#') + '/' + last.replace(/\d+/g, '#');
  }
  function put(u, x){ if (x && L.links.length < 4000) L.links.push({y: 'l', u: u.split('#')[0], x: x.replace(/\s+/g, ' ').trim().slice(0, 160)}) }
  var mine = /^(.*\D)(\d+)(\D*)$/.exec(here);
  function read(d, base){
    Array.prototype.forEach.call(d.querySelectorAll('a[href]'), function(a){
      try { var u = new URL(a.getAttribute('href'), base).href } catch(e) { return }
      if (/^https?:/.test(u) && shape(u) === shape(here)) put(u, a.textContent);
    });
    // Lists that are drawn by the site later stand in its data.
    if (!mine) return;
    Array.prototype.forEach.call(d.querySelectorAll('script:not([src])'), function(s){
      var t = s.textContent;
      if (t.length > 6e6 || t.indexOf(mine[2]) < 0) return;
      var l = [], own = false;
      (t.match(/\{[^{}]*\}/g) || []).forEach(function(o){
        if (o.length > 3000) return;
        try { o = JSON.parse(o) } catch(e) { return }
        var id = '' + o.id, x = o.title || o.name;
        if (!/^\d+$/.test(id) || typeof x !== 'string') return;
        if (id === mine[2]) own = true;
        l.push([mine[1] + id + mine[3], x]);
      });
      if (own) l.forEach(function(i){ put(i[0], i[1]) });
    });
  }
  read(document, here);
  // «/reader/114/5» → «/114-name.html»; «К комиксу», «Оглавление».
  var parts = new URL(here).pathname.split('/').filter(Boolean), id = '';
  parts.slice(0, -1).forEach(function(p){ var m = /^\d+/.exec(p); if (m) id = m[0] });
  var up = parts.slice(0, -1).join('/'), best = null, most = 0;
  Array.prototype.forEach.call(document.querySelectorAll('a[href]'), function(a){
    try { var u = new URL(a.getAttribute('href'), here) } catch(e) { return }
    if (u.host !== location.host || u.href.split('#')[0] === here || shape(u.href) === shape(here)) return;
    var w = (a.textContent + ' ' + (a.title || '')).trim(), p = u.pathname.split('/').filter(Boolean);
    var n = /оглавлени|содержани|(список|все) глав|к (манге|комиксу|тайтлу|описанию)|(all|list of) chapters|table of contents/i.test(w) ? 3
      : id && p.some(function(s){ return new RegExp('^' + id + '(\\D|$)').test(s) }) ? 2
      : up && p.join('/') === up ? 1 : 0;
    if (n > most) { most = n; best = u.href.split('#')[0] }
  });
  if (best) {
    L.done = false;
    fetch(best, {credentials: 'same-origin'}).then(function(r){ return r.ok ? r.text() : '' })
      .then(function(t){ if (t) read(new DOMParser().parseFromString(t, 'text/html'), best) })
      .catch(function(){}).then(function(){ L.done = true });
  }
  return JSON.stringify(L);
})()
''';

/// Null = nothing was said yet.
({bool done, List<WebFile> links})? chapterListSaid(Object? said) {
  Object? j = said;
  for (var i = 0; i < 2 && j is String; i++) {
    try {
      j = jsonDecode(j);
    } catch (_) {
      return null;
    }
  }
  if (j is! Map || j['links'] is! List) return null;
  return (
    done: j['done'] == true,
    links: [for (final x in j['links'] as List) ?WebFile.fromJson(x)],
  );
}

String _bare(String u) => u.split('#').first;

/// Lists of chapters seen on a site, each from the first on.
class WebChapterLists {
  final _lists = <List<WebFile>>[];
  final _names = <String, WebChapterName>{};

  void add(List<WebFile> links) {
    final l = chapterLinks(links);
    if (l.length < 2) return;
    final by = webChapters(l);
    // A link may stand there twice, once as a picture or «Читать».
    final own = <String, WebFile>{};
    for (final f in l) {
      final c = by[f]!, u = _bare(f.url);
      if (c.number.isEmpty && c.volume.isEmpty) continue;
      final had = _names[u];
      if (had == null || _full(c) > _full(had)) _names[u] = c;
      own[u] ??= f;
    }
    if (own.length < 2) return;
    int order(WebFile a, WebFile b) {
      Chapter of(WebFile f) {
        final c = _names[_bare(f.url)]!;
        return Chapter(
          id: '',
          volume: c.volume,
          number: c.number,
          name: c.name,
        );
      }

      return compareChapters(of(a), of(b));
    }

    _lists.add(own.values.toList()..sort(order));
  }

  static int _full(WebChapterName c) =>
      (c.number.isEmpty ? 0 : 4) +
      (c.volume.isEmpty ? 0 : 2) +
      (c.name.isEmpty ? 0 : 1);

  List<WebFile> _with(String url) => _lists
      .where((l) => l.any((f) => _bare(f.url) == _bare(url)))
      .fold(const [], (a, b) => b.length > a.length ? b : a);

  /// Those after [url] in the longest list that has it.
  List<WebFile> after(String url) {
    final l = _with(url);
    final i = l.indexWhere((f) => _bare(f.url) == _bare(url));
    return i < 0 ? const [] : l.sublist(i + 1);
  }

  /// All of the longest list that has [url].
  List<WebFile> whole(String url) => _with(url);

  bool has(String url) => _names.containsKey(_bare(url));

  /// What the list calls it; the page itself is asked for what is missing.
  WebChapterName name(String url, WebChapterName page) {
    final c = _names[_bare(url)];
    if (c == null) return page;
    final same = page.number.isEmpty || page.number == c.number;
    return (
      volume: c.volume.isEmpty && same ? page.volume : c.volume,
      number: c.number.isEmpty ? page.number : c.number,
      name: c.name.isEmpty && same ? page.name : c.name,
    );
  }
}
