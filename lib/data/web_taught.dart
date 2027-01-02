/// How chapters follow one another on a site, shown by the user: the first is
/// open, they go to the second, and from there on it is clear.
library;

import 'dart:convert';

import 'web_chapters.dart';
import 'web_files.dart';
import 'web_photos.dart';

/// Remembers what was touched last on a page, for [tappedScript] on the next.
const watchTapsScript = r'''
(function(){ /*watch taps*/
  if (window.__nottyWatch) return '1';
  window.__nottyWatch = 1;
  function same(s){ return (s || '').replace(/\d+/g, '#').replace(/\s+/g, ' ').trim().slice(0, 300) }
  window.__nottySign = function(e){
    return {n: e.tagName, i: same(e.id), c: same(e.getAttribute('class')), r: same(e.getAttribute('rel')),
      a: same([e.title, e.getAttribute('aria-label')].join(' ')), t: same(e.innerText || e.textContent), h: same(e.innerHTML)};
  };
  function keep(d){ d.from = location.href; try { sessionStorage.setItem('__nottyTap', JSON.stringify(d)) } catch(e) {} }
  document.addEventListener('click', function(ev){
    if (!ev.isTrusted || !ev.target.closest) return;
    var e = ev.target.closest('a,button,[role=button],[onclick]') || ev.target;
    if (e.tagName !== 'SELECT' && e.tagName !== 'OPTION') keep(__nottySign(e));
  }, true);
  var all = document.querySelectorAll('select');
  for (var k = 0; k < all.length; k++) all[k].__nottyWas = all[k].selectedIndex;
  document.addEventListener('change', function(ev){
    var q = ev.target;
    if (q.tagName !== 'SELECT' || q.__nottyWas === undefined || q.__nottyWas === q.selectedIndex) return;
    keep({n: 'SELECT', k: Array.prototype.indexOf.call(document.querySelectorAll('select'), q), d: q.selectedIndex > q.__nottyWas ? 1 : -1});
  }, true);
  return '1';
})()
''';

/// What was touched last on this site, and on what page (`from`).
const tappedScript = r'''
(function(){ /*tapped*/
  try { var s = sessionStorage.getItem('__nottyTap'); sessionStorage.removeItem('__nottyTap'); return s || 'null' } catch(e) { return 'null' }
})()
''';

/// Looks on this page for what was touched on the one before: [seen] are not
/// the next ones.
String taughtScript(Map<String, Object?> rule, Iterable<String> seen) =>
    '(function(){ /*taught*/ var R = ${jsonEncode(rule)}, '
    'seen = ${jsonEncode([...seen])};\n$_taught';

const _taught = r'''
  function number(e){
    var n = window.__nottyBn = (window.__nottyBn || 0) + 1;
    (window.__nottyBtn = window.__nottyBtn || {})[n] = e;
    return n;
  }
  if (R.n === 'SELECT') {
    var q = document.querySelectorAll('select')[R.k], to = q ? q.selectedIndex + R.d : -1;
    if (!q || to < 0 || to >= q.options.length || q.options[to].disabled) return 'null';
    return JSON.stringify({b: number({isConnected: true, scrollIntoView: function(){}, click: function(){
      q.selectedIndex = to;
      q.dispatchEvent(new Event('input', {bubbles: true}));
      q.dispatchEvent(new Event('change', {bubbles: true}));
    }})});
  }
  function same(s){ return (s || '').replace(/\d+/g, '#').replace(/\s+/g, ' ').trim().slice(0, 300) }
  function sign(e){
    return {i: same(e.id), c: same(e.getAttribute('class')), r: same(e.getAttribute('rel')),
      a: same([e.title, e.getAttribute('aria-label')].join(' ')), t: same(e.innerText || e.textContent), h: same(e.innerHTML)};
  }
  var been = {}, best = null, most = 0;
  seen.concat([location.href]).forEach(function(u){ been[u.split('#')[0]] = 1 });
  Array.prototype.forEach.call(document.getElementsByTagName(R.n), function(e){
    if (e.disabled || /(^|[\s_-])disabled/.test(e.getAttribute('class') || '')) return;
    var s = sign(e), href = e.tagName === 'A' ? e.getAttribute('href') || '' : '', url = '';
    if (href && !/^(#|javascript:)/i.test(href)) {
      try { url = new URL(href, document.baseURI).href } catch(x) { return }
      if (!/^https?:/.test(url) || been[url.split('#')[0]]) return;
    }
    // Something of its own has to be the same: a word, a name or a picture.
    var words = R.t && s.t === R.t || R.a && s.a === R.a, name = R.i && s.i === R.i, look = R.h && s.h === R.h;
    if (R.t && s.t !== R.t && !name) return;
    if (!words && !name && !look && !(R.c && s.c === R.c)) return;
    var n = (words ? 4 : 0) + (name ? 4 : 0) + (look ? 2 : 0) + (R.c === s.c ? 2 : 0) + (R.r && R.r === s.r ? 2 : 0);
    // Of equal ones the later: «back» stands before «on».
    if (n >= most) { most = n; best = url ? {u: url} : {e: e} }
  });
  if (!best) return 'null';
  return JSON.stringify(best.u ? best : {b: number(best.e)});
})()
''';

final _digits = RegExp(r'\d+');

/// Which number of the address grew by one from [a] to [b], counted from the
/// end; null = it is not so simple.
int? stepBetween(String a, String b) {
  final x = _digits.allMatches(a).toList(), y = _digits.allMatches(b).toList();
  if (a.replaceAll(_digits, '#') != b.replaceAll(_digits, '#')) return null;
  int? at;
  for (var i = 0; i < x.length; i++) {
    if (x[i][0] == y[i][0]) continue;
    final n = int.tryParse(x[i][0]!), m = int.tryParse(y[i][0]!);
    if (at != null || n == null || m != n + 1) return null;
    at = x.length - i;
  }
  return at;
}

/// The address after [url], where the number [at] grows by one.
String? stepped(String url, int at) {
  final l = _digits.allMatches(url).toList();
  if (at < 1 || at > l.length) return null;
  final m = l[l.length - at];
  final n = int.tryParse(m[0]!);
  if (n == null) return null;
  return url.replaceRange(
    m.start,
    m.end,
    '${n + 1}'.padLeft(m[0]!.startsWith('0') ? m[0]!.length : 0, '0'),
  );
}

String _bare(String u) => u.split('#').first;

/// From the chapter [first] on in the direction of [second], as a page with
/// the links [l] names them; empty = it does not have both.
List<WebFile> chaptersFrom(List<WebFile> l, String first, String second) {
  final a = _bare(first), b = _bare(second);
  bool both(List<WebFile> l) =>
      l.any((f) => _bare(f.url) == a) && l.any((f) => _bare(f.url) == b);
  var line = chapterLinks(l);
  if (!both(line)) {
    line = [
      for (final f in l)
        if (f.page && pageShape(f.url) == pageShape(first)) f,
    ];
  }
  if (!both(line)) return const [];
  final seen = <String>{};
  line = [
    for (final f in line)
      if (seen.add(_bare(f.url))) f,
  ];
  final i = line.indexWhere((f) => _bare(f.url) == a);
  final j = line.indexWhere((f) => _bare(f.url) == b);
  return i < j ? line.sublist(i) : line.sublist(0, i + 1).reversed.toList();
}

/// What the page answered to [taughtScript], with the names it had.
PageAhead? aheadSaid(Object? said, PageAhead was) {
  Object? j = said;
  for (var i = 0; i < 2 && j is String; i++) {
    try {
      j = jsonDecode(j);
    } catch (_) {
      return null;
    }
  }
  final a = PageAhead.of(j);
  return a.any ? PageAhead(url: a.url, press: a.press, names: was.names) : null;
}

Map<String, Object?>? tapSaid(Object? said) {
  Object? j = said;
  for (var i = 0; i < 2 && j is String; i++) {
    try {
      j = jsonDecode(j);
    } catch (_) {
      return null;
    }
  }
  return j is Map && j['n'] is String ? {...j.cast<String, Object?>()} : null;
}
