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
  L.up = best || '';
  return JSON.stringify(L);
})()
''';

/// Null = nothing was said yet.
({bool done, List<WebFile> links, String up})? chapterListSaid(Object? said) {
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
    // The page of the comic itself, as far as it can be told.
    up: '${j['up'] ?? ''}',
  );
}

const _ofList = r'''
  function shape(u){
    try { u = new URL(u) } catch(e) { return '' }
    var l = u.pathname.split('/').filter(Boolean), last = l.pop() || '';
    return u.host + '/' + l.join('/').replace(/\d+/g, '#') + '/' + last.replace(/\d+/g, '#');
  }
  var like = shape(one), links = Array.prototype.filter.call(document.querySelectorAll('a[href]'), function(a){ return shape(a.href) === like });
''';

/// The list of chapters as the page of a comic keeps it in its own data,
/// though it draws thirty at a time: [one] is the address of any of them.
String listInDataScript(String one) =>
    '(function(){ /*list in data*/ var one = ${jsonEncode(one)};\n$_ofList'
    r'''
  var m = /^(.*\D)(\d+)(\D*)$/.exec(one.split('#')[0]), out = [], seen = {};
  if (!m) return JSON.stringify({links: []});
  links.forEach(function(a){ var x = /^(.*\D)(\d+)(\D*)$/.exec(a.href.split('#')[0]); if (x && x[1] === m[1]) seen[x[2]] = 1 });
  var ta = document.createElement('textarea');
  Array.prototype.forEach.call(document.querySelectorAll('script:not([src])'), function(s){
    var t = s.textContent, by = {}, hits = {};
    if (t.length > 6e6 || t.length < 50) return;
    // Of one make with those that are shown: not other comics beside them.
    (t.match(/\{[^{}]*\}/g) || []).forEach(function(o){
      if (o.length > 3000) return;
      try { o = JSON.parse(o) } catch(e) { return }
      var id = '' + o.id, x = o.title || o.name;
      if (!/^\d+$/.test(id) || typeof x !== 'string' || !x.trim()) return;
      var k = Object.keys(o).sort().join();
      (by[k] = by[k] || []).push([id, x]);
      if (seen[id]) hits[k] = (hits[k] || 0) + 1;
    });
    Object.keys(hits).forEach(function(k){
      if (hits[k] > 1 && hits[k] >= Object.keys(seen).length * 0.5 && by[k].length > out.length) out = by[k];
    });
  });
  return JSON.stringify({done: true, links: out.slice(0, 5000).map(function(i){
    ta.innerHTML = i[1];
    return {y: 'l', u: m[1] + i[0] + m[3], x: ta.value.replace(/\s+/g, ' ').trim().slice(0, 160)};
  })});
})()
''';

/// Goes to another page of the list of chapters, one that is not in [done]:
/// says which («0» = the one that is open now, when [done] is empty), or ''
/// when there is no other. Nothing of a comments' list is touched.
String listTurnScript(String one, List<String> done) =>
    '(function(){ /*list turn*/ var one = ${jsonEncode(one)}, done = ${jsonEncode(done)};\n$_ofList'
    r'''
  function e1(e){ return !!e.getClientRects().length }
  function text(e){ return (e.textContent || '').replace(/\s+/g, ' ').trim() }
  function out(o){ return JSON.stringify(o) }
  links = links.filter(e1);
  if (links.length < 2) return out({now: '', to: ''});
  function rowed(e){ return e.closest('a[href]') && links.indexOf(e.closest('a[href]')) >= 0 || links.some(function(a){ return e.contains(a) }) }
  function alien(e){ return !!e.closest('[id*=comment i],[class*=comment i],[class*=review i],[class*=related i],header,footer') }
  // What holds the most of them, not a «read from the first» above.
  var box = links[links.length >> 1];
  while (box.parentElement && links.filter(function(a){ return box.contains(a) }).length < links.length * 0.6) box = box.parentElement;
  function inRow(e){
    for (var x = e; x && x !== box && box.contains(x); x = x.parentElement) if (links.some(function(a){ return x.contains(a) })) return true;
    return false;
  }
  function marked(e){
    for (var i = 0; i < 2 && e; i++, e = e.parentElement) {
      if (e.getAttribute('aria-current') || /(^|[\s_-])(active|current|selected|is-active|curr)([\s_-]|$)/i.test(e.getAttribute('class') || '')) return true;
    }
    return false;
  }
  function go(e){ e.scrollIntoView({block: 'center'}); e.click() }
  var can = 'a,button,[role=button],[onclick],li,span,div,b,strong,em';
  for (var up = box, n = 0; up && n < 7; up = up === document.body ? null : up.parentElement, n++) {
    // «1–30», «31–60» to choose from.
    var q = Array.prototype.find.call(up.querySelectorAll('select'), function(q){
      return e1(q) && !alien(q) && q.options.length > 1 && Array.prototype.filter.call(q.options, function(x){ return /\d+\s*[-–—.]+\s*\d+\D{0,9}$/.test(x.text) }).length >= q.options.length - 1;
    });
    if (q) {
      var now = 's' + q.selectedIndex;
      if (!done.length) return out({now: now, to: '0'});
      for (var i = 0; i < q.options.length; i++) if (done.indexOf('s' + i) < 0) {
        q.selectedIndex = i;
        q.dispatchEvent(new Event('input', {bubbles: true}));
        q.dispatchEvent(new Event('change', {bubbles: true}));
        return out({now: now, to: 's' + i});
      }
      return out({now: now, to: ''});
    }
    var all = Array.prototype.filter.call(up.querySelectorAll(can), function(e){ return e.childElementCount < 3 && text(e).length < 24 && e1(e) && !alien(e) && !rowed(e) && !inRow(e) });
    // The innermost: «li» holds «a» with the same number.
    var tell = /^(\d{1,4}|(глав[аы]?\s*)?\d{1,5}\s*[-–—]\s*\d{1,5})$/i;
    var nums = all.filter(function(e){ return tell.test(text(e)) && !Array.prototype.some.call(e.children, function(c){ return tell.test(text(c)) }) });
    var groups = [];
    nums.forEach(function(e){
      for (var c = e.parentElement, i = 0; c && i < 3; c = c.parentElement, i++) {
        var l = nums.filter(function(x){ return c.contains(x) });
        if (l.length > 1) { if (!groups.some(function(g){ return g.c === c })) groups.push({c: c, l: l}); return }
      }
    });
    var g = groups.find(function(g){
      var t = g.l.map(text), k = t.map(function(x){ return parseInt(/\d+/.exec(x)[0]) });
      // Numbers of pages go up; a year or a count beside another does not.
      return new Set(t).size === t.length && k.every(function(x, i){ return !i || x > k[i - 1] }) && (k[0] === 1 || g.l.some(marked) || /pag|nav/i.test(g.c.tagName + g.c.className));
    });
    if (g) {
      var on = g.l.find(marked) || g.l.find(function(e){ return e.tagName !== 'A' && !e.closest('a,button') && g.l.some(function(x){ return x.closest('a,button') }) });
      var nowN = on ? text(on) : '';
      if (!done.length) return out({now: nowN || text(g.l[0]), to: '0'});
      var next = g.l.find(function(e){ return e !== on && done.indexOf(text(e)) < 0 });
      if (next) { var t2 = text(next); go(next.closest('a,button') || next); return out({now: nowN, to: t2}) }
      return out({now: nowN, to: ''});
    }
    var more = all.concat(Array.prototype.slice.call(up.querySelectorAll('button,a'))).find(function(e){
      return e1(e) && !alien(e) && !rowed(e) && !e.disabled && /^(показать|загрузить|смотреть|открыть|ещё|еще|все|весь|show|load|view|see)\b.{0,30}$|^(показать|загрузить|смотреть|открыть|ещё|еще|все|весь)(\s.{0,30})?$/i.test(text(e)) && /ещё|еще|больше|все|весь|полност|остальн|далее|more|all/i.test(text(e));
    });
    if (more) {
      if (!done.length) return out({now: 'm', to: '0'});
      if (more.tagName === 'A' && /^https?:/.test(more.href) && more.href.split('#')[0] !== location.href.split('#')[0] && !/глав|chapter/i.test(text(more))) continue;
      go(more);
      return out({now: 'm', to: 'm' + done.length});
    }
  }
  return out({now: '', to: ''});
})()
''';

/// What [listTurnScript] said: where it was and where it has gone.
({String now, String to}) listTurned(Object? said) {
  Object? j = said;
  for (var i = 0; i < 2 && j is String; i++) {
    try {
      j = jsonDecode(j);
    } catch (_) {
      break;
    }
  }
  return j is Map
      ? (now: '${j['now'] ?? ''}', to: '${j['to'] ?? ''}')
      : (now: '', to: '');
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
