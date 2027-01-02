/// Photos of a web page the user has opened: which they are, in what order,
/// where the biggest copy of each lies. Only what the page itself shows.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/avif.dart';

import 'package:html/parser.dart' as html;

import 'web_files.dart';

/// One photo of a page.
class WebPhoto {
  /// The same photo at another visit: the page of its own, else its address
  /// without what changes.
  final String key;

  /// The best address the page names, and the one it shows.
  final String url, thumb;

  /// The photo's own page, when a tap leads there.
  final String? page;

  /// Points of what was shown, 0 = not known.
  final int width, height;

  const WebPhoto({
    required this.key,
    required this.url,
    required this.thumb,
    this.page,
    this.width = 0,
    this.height = 0,
  });

  static WebPhoto? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = '${j['u'] ?? ''}', key = '${j['k'] ?? ''}';
    if (!isWebAddress(url) && !isOwnOfPage(url) || key.isEmpty) return null;
    final thumb = '${j['t'] ?? ''}', page = '${j['p'] ?? ''}';
    return WebPhoto(
      key: key,
      url: url,
      thumb: isWebAddress(thumb) || isOwnOfPage(thumb) ? thumb : url,
      page: isWebAddress(page) ? page : null,
      width: (j['w'] as num?)?.toInt() ?? 0,
      height: (j['h'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A picture the page keeps itself («blob:», «data:»): nobody else has it.
bool isOwnOfPage(String s) => s.startsWith(RegExp('(blob|data):'));

bool isWebAddress(String s) {
  final u = Uri.tryParse(s);
  return u != null &&
      (u.scheme == 'https' || u.scheme == 'http') &&
      u.host.contains('.');
}

/// What was typed or pasted as an address; null = there is none in it.
String? addressIn(String s) {
  final t = s.trim();
  final m = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(t);
  if (m != null) {
    final u = m[0]!.replaceFirst(RegExp(r'[)\],.;»"]+$'), '');
    return isWebAddress(u) ? u : null;
  }
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  final u = 'https://$t';
  return isWebAddress(u) ? u : null;
}

/// What both scripts below see on a page: photos («p»), files («f») and, when
/// asked for, links to other pages of the site («l»), in their order, with
/// the elements they are.
const _items = r'''
  function abs(u){ try { return new URL(u, document.baseURI).href } catch(e) { return '' } }
  function web(u){ return /^https?:/i.test(u) }
  var file = /\.(jpe?g|jfif|png|webp|gif|avif|heic|heif|bmp|tiff?)(:\w+)?([?#]|$)/i;
  function biggest(set){
    var best = '', most = 0;
    (set || '').split(/,\s+/).forEach(function(p){
      var m = p.trim().split(/\s+/), n = parseFloat(m[1]) || 1;
      if (m[0] && n > most) { most = n; best = m[0] }
    });
    return best;
  }
  var packed = /\.(zip|cbz|rar|cbr|7z|cb7|tar|cbt|pdf|epub|fb2|djvu|mobi|azw3|docx?|rtf|txt|mp4|mkv|webm|avi|mov|mp3|flac|m4a|ogg|opus|wav)$/i;
  // Frames of the site itself and the insides of its own elements too.
  function roots(){
    var l = [document];
    for (var i = 0; i < l.length && i < 40; i++) {
      l[i].querySelectorAll('iframe').forEach(function(f){
        try { if (f.contentDocument && f.contentDocument.body && f.clientWidth > 200 && f.clientHeight > 200) l.push(f.contentDocument) } catch(e) {}
      });
      if (i < 5) l[i].querySelectorAll('*').forEach(function(e){ if (e.shadowRoot) l.push(e.shadowRoot) });
    }
    return l;
  }
  function every(what, f){ roots().forEach(function(d){ d.querySelectorAll(what).forEach(f) }) }
  // «↓» without a word: told by what it is called in the page.
  var app = /прилож|\bapps?\b|android|\bios\b/i;
  function takes(e){
    var w = text(e);
    if (w.length > 60) return false;
    var s = [w, e.title, e.getAttribute('aria-label'), e.getAttribute('class'), e.id, e.getAttribute('onclick')];
    e.querySelectorAll('svg,use,i,span,img').forEach(function(x){ s.push(x.getAttribute('class'), x.getAttribute('href'), x.getAttribute('xlink:href'), x.getAttribute('alt')) });
    s = s.join(' ');
    return /download|скача|(^|[\s_-])dl([\s_-]|$)/i.test(s) && !/downloaded|скачан/i.test(s) && !app.test(s);
  }
  function button(e){
    var n = e.__nottyN;
    if (!n) { n = e.__nottyN = window.__nottyBn = (window.__nottyBn || 0) + 1; (window.__nottyBtn = window.__nottyBtn || {})[n] = e }
    return n;
  }
  function shape(u){
    u = new URL(u);
    var l = u.pathname.split('/').filter(Boolean), last = l.pop() || '';
    return u.host + '/' + l.length + '/' + l.join('/').replace(/\d+/g, '#') + (/\d/.test(last) ? '/#' : '');
  }
  function outside(e){ return !!e.closest('header,nav,footer,[role=banner],[role=navigation]') }
  function text(e){ return ((e && (e.innerText || e.textContent)) || '').replace(/\s+/g, ' ').trim() }
  function decoded(u){ try { return decodeURIComponent(u) } catch(e) { return u } }
  function named(href){
    var path = href.split(/[?#]/)[0];
    if (packed.test(decoded(path)) && path.split('/').length > 3) return decoded(path.split('/').pop());
    var got = '';
    (href.split('?')[1] || '').split('#')[0].split('&').forEach(function(q){
      var v = decoded(q.split('=').slice(1).join('=').replace(/\+/g, ' ')).split('/').pop();
      if (packed.test(v)) got = v;
    });
    return got;
  }
  // What stands around a button that only says «Скачать».
  var mute = /^\W*(скачать|загрузить|сохранить|открыть|читать|download|get|save|open|read|dl|direct|link|ссылка|файл|file|здесь|here|zip|cbz|cbr|rar|7z|pdf|epub|fb2|[\d.,\s]*(гб|мб|кб|gb|mb|kb|gib|mib|kib)|\W)*$/i;
  function around(a){
    var own = text(a) || a.getAttribute('title') || a.getAttribute('aria-label') || '';
    if (own && !mute.test(own)) return own.slice(0, 200);
    var pic = a.querySelector('img[alt]');
    if (pic && pic.alt.trim()) return pic.alt.trim().slice(0, 200);
    for (var e = a.parentElement, i = 0; e && i < 5 && e !== document.body; e = e.parentElement, i++) {
      if (e.querySelectorAll('a[href]').length > 6) break;
      var h = e.querySelector('h1,h2,h3,h4,h5,[class*=title],[class*=name]');
      var t = text(h);
      if (!t) {
        // A row leads to what it is of.
        e.querySelectorAll('a[href]').forEach(function(x){ var w = text(x); if (x !== a && !t && w.length > 2 && !mute.test(w)) t = w });
      }
      if (!t) {
        var c = e.cloneNode(true);
        c.querySelectorAll('button,script,style').forEach(function(x){ x.remove() });
        t = (c.textContent || '').replace(/\s+/g, ' ').replace(/(скачать|загрузить|download)(?![a-zа-яё])/gi, ' ')
          .replace(/[(\[]?\s*\d+([.,]\d+)?\s*(гб|мб|кб|gb|mb|kb|gib|mib|kib)\s*[)\]]?/gi, ' ').replace(/\s+/g, ' ').trim();
      }
      if (t && !mute.test(t)) return t.slice(0, 200);
    }
    return '';
  }
  function beside(a){
    var size = /\d+(?:[.,]\d+)?\s*(?:гб|мб|кб|gb|mb|kb|gib|mib|kib)(?![a-zа-яё])/i, m = size.exec(text(a));
    for (var e = a.parentElement, i = 0; !m && e && i < 3 && e !== document.body; e = e.parentElement, i++) {
      if (e.querySelectorAll('a[href]').length > 4) break;
      m = size.exec(text(e));
    }
    return m ? m[0] : '';
  }
  var begins = /^\W*(начать|продолжить|читать|первая глава|последняя глава|start|continue|read|first chapter|last(est)? chapter)(?![a-zа-яё])/i;
  function items(links){
    var out = [], here = {}, shared = {}, stand = window.__nottyStand = window.__nottyStand || {};
    every('img', function(e){ var u = e.currentSrc || e.src; if (u) shared[u] = (shared[u] || 0) + 1 });
    function put(t, key, e, d){
      var was = here[t + key];
      d.k = key; d.y = t === 'b' ? 'f' : t;
      if (was) {
        was.es.push(e);
        // «Начать чтение» leads to the first chapter too: the chapter is its
        // row in the list and stands there.
        if (t !== 'l' || d.x.length < 2 || !(begins.test(was.d.x) && !begins.test(d.x) || /\d/.test(d.x) && !/\d/.test(was.d.x))) return;
        out.splice(out.indexOf(was), 1);
        was.e = e; was.d = d;
        out.push(was);
        return;
      }
      out.push(here[t + key] = {t: t, id: t + key, e: e, es: [e], d: d});
    }
    function add(e, src, better, w, h){
      if (/^data:/.test(src)) {
        var D = window.__nottyOwn = window.__nottyOwn || {of: {}, n: 0};
        var id = e.__nottyD && D.of[e.__nottyD] === src ? e.__nottyD : 'data:own/' + (++D.n);
        D.of[id] = src; e.__nottyD = id; src = id;
      } else src = abs(src);
      var own = /^(blob|data):/.test(src);
      if (!web(src) && !own || /\.svg([?#]|$)/i.test(src)) return;
      var r = e.getBoundingClientRect();
      var sw = Math.max(r.width, 0), sh = Math.max(r.height, 0);
      // The next pages of a reader wait out of sight.
      var waits = !sw && !sh && w >= 500 && h >= 500;
      if (Math.min(sw, sh) < 80 && !waits || outside(e)) return;
      if (w && h && Math.min(w, h) < 100) return;
      if (!waits && sw < 200 && parseFloat(getComputedStyle(e).borderTopLeftRadius) >= sw / 2 - 1) return;
      var a = e.closest('a[href]'), href = a ? abs(a.getAttribute('href')) : '', page = '';
      better = better ? abs(better) : '';
      if (web(href)) {
        if (file.test(href) && !/\/(wiki|File:)/i.test(href)) better = href;
        // The cover of an archive is a picture by itself.
        else if (href.split('#')[0] !== location.href.split('#')[0] && !named(href)) page = href;
      }
      var url = web(better) ? better : src;
      // Several photos in one link are told apart by their own addresses.
      var one = page && a.querySelectorAll('img').length < 2;
      var key = one ? page.split('#')[0].split('?')[0] : url.split('#')[0].split('?')[0];
      if (one && page.indexOf('?') > 0 && !/\/photo-?\d/.test(page)) key = page.split('#')[0];
      // One photo, whichever of the site's addresses it was opened by.
      key = key.replace(/^https?:\/\/(m\.|www\.)?vk\.(com|ru)\//, 'https://vk.com/');
      put('p', key, e, {u: url, t: src, p: page, w: w || 0, h: h || 0});
    }
    every('img,[style*="background-image"],a,button,[role=button]', function(e){
      if (e.tagName !== 'IMG' && !e.style.backgroundImage) {
        var bare = e.tagName !== 'A' || /^(#.*|javascript:.*|)$/i.test(e.getAttribute('href') || '');
        if (bare) {
          if (!outside(e) && takes(e) && e.getClientRects().length) put('b', '' + button(e), e, {u: location.href, b: button(e), x: around(e), s: beside(e)});
          return;
        }
      }
      if (e.tagName === 'A') {
        var href = abs(e.getAttribute('href'));
        if (web(href) && !outside(e)) {
          var words = text(e), said = e.getAttribute('download') || '';
          var name = packed.test(said) ? said : named(href) || (packed.test(words) ? words : '');
          var key = href.split('#')[0], same = key === location.href.split('#')[0];
          var asks = /^\W*(скачать|загрузить|download)(?![a-zа-яё])/i.test(words) && !app.test(words) || words.length < 3 && !e.querySelector('img') && takes(e);
          if (name || (!same && (e.hasAttribute('download') || asks))) {
            put('f', key, e, {u: href, n: name, x: around(e), s: beside(e)});
          } else if (links && !same && !file.test(href) && new URL(href).host === location.host &&
              (words.length > 1 || e.querySelector('img')) && e.getClientRects().length) {
            put('l', key, e, {u: href, x: around(e)});
          }
        }
        if (!e.style.backgroundImage) return;
      }
      if (e.tagName !== 'IMG') {
        var m = /url\(["']?([^"')]+)/.exec(e.style.backgroundImage || '');
        if (m) add(e, m[1], e.getAttribute('data-src') || '');
        return;
      }
      var d = e.dataset, set = biggest(e.srcset);
      var pic = e.closest('picture');
      if (!set && pic) { var q = pic.querySelector('source[srcset]'); if (q) set = biggest(q.srcset) }
      var better = d.full || d.original || d.largeFile || d.origFile || d.zoomImage || d.large || set || d.src || d.lazySrc || biggest(d.srcset || d.lazySrcset) || '';
      // However else a site calls what it shows later.
      if (!better) Array.prototype.forEach.call(e.attributes, function(x){
        if (!better && /^data-/.test(x.name) && file.test(x.value) && !/\s/.test(x.value.trim())) better = x.value.trim();
      });
      var src = e.currentSrc || e.src || better;
      if (/^data:/.test(src) && (better || src.length < 3000)) src = better;
      // One picture in the place of many that are to come.
      if (!better && (shared[src] > 2 || stand[src])) { stand[src] = 1; return }
      // Not come yet: looked at again after the next step.
      if (!src || (!e.complete && !e.naturalWidth && !better && !e.getAttribute('src'))) return;
      add(e, src, better, e.naturalWidth, e.naturalHeight);
    });
    // Pages put as the ground of plain boxes by the site's own styles.
    if (out.filter(function(i){ return i.t === 'p' }).length < 3) {
      var n = 0;
      every('div,span,li,section,figure,a', function(e){
        if (e.clientWidth < 200 || e.clientHeight < 200 || ++n > 800 || e.style.backgroundImage) return;
        var m = /^url\(["']?([^"')]+)/.exec(getComputedStyle(e).backgroundImage || '');
        if (m) add(e, m[1], '');
      });
      // They were looked for last but stand among the others.
      if (n && roots().length === 1) out.sort(function(a, b){
        return a.e === b.e ? 0 : a.e.compareDocumentPosition(b.e) & 4 ? -1 : 1;
      });
    }
    return out;
  }
  // «Понравилась глава?», «С этим читают»: what stands below is not of it.
  var below = /^\W*(понравил(а|о)сь|с этим (читают|смотрят)|(вам )?(может|также|тоже) .*(понрав|читают)|похож(ее|ие)|рекоменд|читайте также|советуем|смотрите также|(последние )?комментари|оставить комментарий|you (may|might) (also )?like|related|recommend|similar|переводчики (тайтла|манги|комикса)|команд[аы], работавш|more like this|comments?\b|(did you )?like (this|the) chapter)/i;
  function belows(){
    var l = [];
    roots().forEach(function(d){
      var w = d.ownerDocument || d, t = w.createTreeWalker(d.body || d, 4), x;
      while ((x = t.nextNode()) && l.length < 60) {
        var s = x.nodeValue.trim(), e = x.parentElement;
        if (s.length > 4 && s.length < 60 && below.test(s) && e && !/^(SCRIPT|STYLE|NOSCRIPT|OPTION)$/.test(e.tagName) &&
            e.getClientRects().length && !outside(e) && getComputedStyle(e).position !== 'fixed') l.push(e);
      }
    });
    return l;
  }
  // «1 / 64», a list «Страница 1 … 64». Not «9 / 10» of a mark: a counter
  // begins with one or goes on with the page.
  function said(S){
    var most = 0, c = S.counts = S.counts || {};
    roots().forEach(function(d){
      var w = d.ownerDocument || d, t = w.createTreeWalker(d.body || d, 4), x, i = 0;
      while ((x = t.nextNode()) && ++i < 20000) {
        var s = x.nodeValue;
        if (s.length > 40 || !/\d/.test(s) && !/[\/]/.test(s)) continue;
        var e = x.parentElement;
        if (!e || e.childNodes.length > 8 || /^(SCRIPT|STYLE|NOSCRIPT)$/.test(e.tagName)) continue;
        s = e.textContent.replace(/\s+/g, ' ').trim();
        // The two numbers may stand in elements of their own.
        if (!/^\d+\s*(\/|из|of)\s*\d+$/.test(s) && e.parentElement && s.length < 8 && e.parentElement.childNodes.length < 9 && e.parentElement.textContent.length < 40) s = e.parentElement.textContent.replace(/\s+/g, ' ').trim();
        var m = /^(?:стр(?:аница|\.)?|page)?\s*(\d{1,4})\s*(?:\/|из|of)\s*(\d{1,4})$/i.exec(s);
        if (!m || +m[1] > +m[2] || +m[2] < 3) continue;
        if (c[m[2]] === undefined) c[m[2]] = m[1];
        if ((m[1] === '1' || c[m[2]] !== m[1]) && +m[2] > most) most = +m[2];
      }
      d.querySelectorAll('select').forEach(function(q){
        var o = q.options, n = o.length;
        if (n < 3 || n > 999) return;
        var ok = Array.prototype.every.call(o, function(x, i){ return /^(стр(аница|\.)?|page)?\s*\d+(\s*(\/|из|of)\s*\d+)?$/i.test(x.text.trim()) && parseInt(/\d+/.exec(x.text)[0]) === i + 1 });
        if (ok && /pag|стр/i.test(q.id + q.name + q.className + o[0].text) && n > most) most = n;
      });
    });
    return most;
  }
  // The list of photos each one is in: the nearest thing with three of them.
  function groups(l){
    var of = new Map(), by = [];
    l.forEach(function(i){
      for (var e = i.e.parentElement; e; e = e.parentElement) of.set(e, (of.get(e) || 0) + 1);
    });
    return l.map(function(i){
      var e = i.e.parentElement;
      while (e && of.get(e) < 3) e = e.parentElement;
      if (!e) return 0;
      if (!e.__nottyG) e.__nottyG = window.__nottyGn = (window.__nottyGn || 0) + 1;
      return e.__nottyG;
    });
  }
  // Where the next chapter is: its address or a button; and all the names the
  // page gives itself, the chapter chosen in a list first.
  function ahead(){
    var names = [], list = null, next = '';
    every('select', function(q){
      if (list || q.options.length < 2 || q.selectedIndex < 0) return;
      var t = text(q.options[q.selectedIndex]);
      if (!/глав|chapter|выпуск|\bch\b|^\s*\d+\s*[-–—]\s*\d/i.test(t)) return;
      list = q; names.push(t);
      function number(o){ var m = o && text(o).match(/\d+(\.\d+)?/g); return m ? m.map(Number) : [] }
      function later(a, b){ for (var i = 0; i < Math.min(a.length, b.length); i++) if (a[i] !== b[i]) return a[i] > b[i]; return false }
      var now = number(q.options[q.selectedIndex]);
      [q.selectedIndex - 1, q.selectedIndex + 1].forEach(function(i){
        var o = q.options[i];
        if (o && later(number(o), now) && /[\/]/.test(o.value)) next = abs(o.value);
      });
    });
    var h1 = document.querySelector('h1'), og = document.querySelector('meta[property="og:title"]');
    names.push(text(h1), og && og.content || '', document.title || '');
    var strong = /^(?:к )?глав[аеу] \d+(?:\.\d+)?\s*(?:>|»|›|→)|^\W*((перейти )?(к |на )?след(ующ(ая|ей|ую)|\.)? глав|следующий выпуск|next (chapter|episode))/i;
    var called = /next[-_ ]?(chapter|chap|ch\b)|chapter[-_ ]?next/i;
    var weak = /^\W*(следующая|вперёд|вперед|далее|дальше|next)\W*$|^\s*(>{1,3}|»{1,2}|≫|›{1,2}|→|❯)\s*$/i;
    var here = location.href.split('#')[0], best = null, rank = 0;
    if (web(next) && new URL(next).host === location.host && next.split('#')[0] !== here) return {u: next, names: names};
    every('a,button,[role=button],[onclick]', function(e){
      if (!e.getClientRects().length && e.tagName !== 'A' || e.disabled || /disabled/.test(e.className || '')) return;
      var w = (e.innerText || e.textContent || '').replace(/\s+/g, ' ').trim();
      if (w.length > 60) return;
      var more = [e.title, e.getAttribute('aria-label')].filter(Boolean);
      var r = [w].concat(more).some(function(s){ return strong.test(s) }) ? 3
        : called.test([e.id, e.getAttribute('class'), e.getAttribute('data-action')].join(' ')) ? 2
        : weak.test(w) || more.some(function(s){ return weak.test(s) }) || /(^|\s)next(\s|$)/.test(e.getAttribute('rel') || '') ? 1 : 0;
      if (r <= rank) return;
      var href = e.tagName === 'A' ? abs(e.getAttribute('href') || '') : '';
      if (web(href) && !/^(#|javascript:)/i.test(e.getAttribute('href'))) {
        if (new URL(href).host !== location.host || href.split('#')[0] === here) return;
        // A bare arrow may lead anywhere: only to a page like this one.
        if (r === 1 && shape(href) !== shape(here)) return;
        best = {u: href}; rank = r;
      } else if (r > 1) { best = {b: button(e)}; rank = r }
    });
    // On the last page the same arrow goes on to the next chapter, maybe.
    if (!best) {
      var P = pager(), T = P && P.k === P.n && !P.sel && turner(P, 1);
      if (T) best = {g: 1, b: button({isConnected: true, scrollIntoView: function(){}, click: T})};
    }
    best = best || {};
    best.names = names;
    return best;
  }
  // «Страница 1 / 5» of a reader that shows one at a time, and what turns it.
  function pager(){
    var best = null;
    every('select', function(q){
      var n = q.options.length;
      if (best || n < 2 || n > 999 || !e1(q)) return;
      if (Array.prototype.every.call(q.options, function(x, i){ return /^(стр(аница|\.)?|page)?\s*\d+(\s*(\/|из|of)\s*\d+)?$/i.test(x.text.trim()) && parseInt(/\d+/.exec(x.text)[0]) === i + 1 }) &&
          /pag|стр/i.test(q.id + q.name + q.className + q.options[0].text)) best = {k: q.selectedIndex + 1, n: n, e: q, sel: true};
    });
    if (best) return best;
    var t = document.createTreeWalker(document.body, 4), x, i = 0;
    while ((x = t.nextNode()) && ++i < 20000) {
      if (x.nodeValue.length > 40 || !/[\d\/]/.test(x.nodeValue)) continue;
      var e = x.parentElement;
      if (!e || !e1(e) || /^(SCRIPT|STYLE|NOSCRIPT|OPTION)$/.test(e.tagName)) continue;
      for (var up = 0; up < 2 && e; up++, e = e.parentElement) {
        var s = e.textContent.replace(/\s+/g, ' ').trim();
        if (s.length > 40) break;
        var m = /^(стр(?:аница|\.)?|page)?\s*(\d{1,4})\s*(?:\/|из|of)\s*(\d{1,4})\W*$/i.exec(s);
        if (!m || +m[2] > +m[3] || +m[2] < 1 || +m[3] < (m[1] ? 2 : 3)) continue;
        if (!best || m[1] && !best.w) best = {k: +m[2], n: +m[3], e: e, w: !!m[1]};
        break;
      }
    }
    return best;
  }
  function e1(e){ return !!e.getClientRects().length }
  // What leads to the next page ([d] = 1) or the one before; never to another
  // chapter.
  function turner(P, d){
    if (P.sel) return function(){
      P.e.selectedIndex += d;
      P.e.dispatchEvent(new Event('input', {bubbles: true}));
      P.e.dispatchEvent(new Event('change', {bubbles: true}));
    };
    var here = location.href.split('#')[0], can = 'a,button,[role=button],[onclick]';
    var sign = d > 0 ? /(^|[^a-z])(next|right|forward)([^a-z]|$)|след|вперёд|вперед|далее|дальше/i : /(^|[^a-z])(prev(ious)?|left|back(ward)?)([^a-z]|$)|пред|назад/i;
    var bare = d > 0 ? /^(>|›|»|→|❯)$/ : /^(<|‹|«|←|❮)$/;
    function fits(b){
      if (!e1(b) || b.contains(P.e) || b.disabled) return false;
      if (b.tagName === 'A') {
        var h = abs(b.getAttribute('href') || '');
        if (web(h) && h.split('#')[0] !== here) return false;
      }
      return !/глав|chapter|chap\b/i.test([text(b), b.title, b.getAttribute('aria-label'), b.getAttribute('class')].join(' '));
    }
    for (var up = P.e.parentElement, n = 0; up && up !== document.body && n < 5; up = up.parentElement, n++) {
      var l = Array.prototype.filter.call(up.querySelectorAll(can), fits);
      if (l.length > 24) return null;
      var hit = l.find(function(b){
        return bare.test(text(b)) || sign.test([text(b), b.title, b.getAttribute('aria-label'), b.getAttribute('class'), b.innerHTML.length < 600 ? b.innerHTML : ''].join(' '));
      });
      // Two alike side by side without a word: back and on.
      if (!hit) l.some(function(b){
        var two = Array.prototype.filter.call(b.parentElement.children, function(x){ return x.matches(can) });
        if (two.length === 2 && two[0] === b && two.every(function(x){ return fits(x) && text(x).length < 2 })) { hit = two[d > 0 ? 1 : 0]; return true }
      });
      if (hit) return function(){ hit.click() };
    }
    return null;
  }
  function scroller(){
    var box = document.scrollingElement || document.documentElement, area = 0;
    if (box.scrollHeight <= innerHeight + 50) {
      every('html,main,div,section,ul', function(x){
        if (x !== document.documentElement && x.scrollHeight > x.clientHeight + 200 && x.clientHeight * x.clientWidth > area &&
            (x.tagName === 'HTML' || /auto|scroll|overlay/.test(getComputedStyle(x).overflowY))) { area = x.clientHeight * x.clientWidth; box = x }
      });
    }
    return box;
  }
  // Places where pictures are to come but none stands: [now], all that do.
  function holes(now, only){
    var l = [], has = new Set(), lists = new Set();
    now.forEach(function(i){
      if (i.t !== 'p') return;
      lists.add(i.e.parentElement);
      if (i.e.parentElement) lists.add(i.e.parentElement.parentElement);
      for (var e = i.e; e; e = e.parentElement) has.add(e);
    });
    var n = 0;
    every('img,div,li,section,figure,span,p,a', function(e){
      if (l.length > 400 || ++n > 6000 || has.has(e) || only && !only.contains(e) || outside(e)) return;
      if (e.clientWidth < innerWidth * 0.4 || e.clientHeight < 150) return;
      if (e.tagName !== 'IMG') {
        if (e.querySelector('iframe,video,canvas,form,input') || text(e).length > 14) return;
        for (var i = 0; i < e.children.length; i++) if (e.children[i].clientHeight >= 150) return;
        var up = e.parentElement, like = up ? Array.prototype.filter.call(up.children, function(x){ return x.tagName === e.tagName && x.className === e.className }).length : 0;
        if (like < 3 && !lists.has(up)) return;
      }
      l.push(e);
    });
    return l;
  }
  // The pages a chapter is made of, where the page itself carries the whole
  // list for its reader: of the same folder as those seen.
  function listed(seen){
    var by = {}, best = '', all = 0;
    function dir(u){ return u.split(/[?#]/)[0].replace(/[^\/]*$/, '') }
    Object.keys(seen).forEach(function(u){ if (web(u)) { all++; var d = dir(u); by[d] = (by[d] || 0) + 1; if (!best || by[d] > by[best]) best = d } });
    if (!best || by[best] < 2 || by[best] < all * 0.6) return [];
    var got = [];
    Array.prototype.forEach.call(document.scripts, function(s){
      var t = s.src ? '' : s.textContent || '';
      if (t.length < 50 || t.length > 3e6) return;
      t = t.replace(/\\u002[fF]/g, '/').replace(/\\\//g, '/').replace(/&amp;/g, '&');
      var re = /(?:https?:)?\/\/[^"'`\s\\<>)]+/g, m, run = [], at = 0, had = {};
      function close(){
        var hit = run.filter(function(u){ return seen[u.split(/[?#]/)[0]] }).length;
        if (hit >= by[best] * 0.8 && run.length > got.length && run.length < 1000) got = run;
        run = []; had = {};
      }
      while ((m = re.exec(t))) {
        var u = abs(m[0]), k = u.split(/[?#]/)[0];
        if (dir(u) !== best || !file.test(u)) continue;
        if (run.length && m.index - at > 400) close();
        at = m.index + m[0].length;
        if (!had[k]) { had[k] = 1; run.push(u) }
      }
      close();
    });
    var other = shortened(seen);
    return other.length > got.length ? other : got;
  }
  // The same where the list has no full addresses, only the ends of them: a
  // reader puts the rest itself. Looked for in the scripts and in what they
  // have left in the page.
  function shortened(seen){
    var want = Object.keys(seen).filter(web), out = [], n = 0;
    if (!want.length) return out;
    function weigh(l){
      if (l.length < 2 || l.length > 999 || l.length <= out.length) return;
      for (var i = 0; i < l.length; i++) if (typeof l[i] !== 'string' || l[i].length > 400 || !file.test(l[i])) return;
      function bare(x){ return x.split(/[?#]/)[0].replace(/^(\.?\/)+/, '') }
      var before = {}, hits = 0, best = '';
      want.forEach(function(u){
        var x = l.find(function(x){ return /^(https?:)?\/\//.test(x) ? abs(x).split(/[?#]/)[0] === u : u.slice(-bare(x).length - 1) === '/' + bare(x) });
        if (x === undefined) return;
        hits++;
        var b = /^(https?:)?\/\//.test(x) ? '' : u.slice(0, u.length - bare(x).length);
        before[b] = (before[b] || 0) + 1;
        if (!best || before[b] > before[best]) best = b;
      });
      if (!hits || hits < want.length * 0.6 || Object.keys(before).length > 1) return;
      var had = {};
      out = l.map(function(x){ return best ? best + x.replace(/^(\.?\/)+/, '') : abs(x) }).filter(function(x){ return had[x] ? false : (had[x] = true) });
    }
    function walk(x, deep){
      if (!x || typeof x !== 'object' || deep > 7 || ++n > 40000) return;
      if (Array.isArray(x)) {
        if (typeof x[0] === 'string') return weigh(x);
        if (x[0] && typeof x[0] === 'object' && !Array.isArray(x[0])) Object.keys(x[0]).slice(0, 30).forEach(function(k){
          if (typeof x[0][k] === 'string' && file.test(x[0][k])) weigh(x.map(function(y){ return y && y[k] }));
        });
        for (var i = 0; i < x.length && i < 999; i++) walk(x[i], deep + 1);
        return;
      }
      var p = Object.getPrototypeOf(x);
      if (p && p !== Object.prototype && p.constructor && p.constructor.name !== 'Object') return;
      Object.keys(x).slice(0, 400).forEach(function(k){ try { walk(x[k], deep + 1) } catch(e) {} });
    }
    Array.prototype.forEach.call(document.scripts, function(s){
      var t = s.src ? '' : s.textContent || '';
      if (t.length < 20 || t.length > 3e6) return;
      if (/json/i.test(s.type)) { try { walk(JSON.parse(t), 0) } catch(e) {} return }
      var re = /\[\s*(?:"[^"\n]{3,400}"\s*,\s*)+"[^"\n]{3,400}"\s*,?\s*\]|\[\s*(?:'[^'\n]{3,400}'\s*,\s*)+'[^'\n]{3,400}'\s*,?\s*\]/g, m;
      while ((m = re.exec(t))) if (file.test(m[0].replace(/["',\]\s]+$/, ''))) weigh((m[0].match(/"[^"\n]+"|'[^'\n]+'/g) || []).map(function(x){ return x.slice(1, -1).replace(/\\u002[fF]/g, '/').replace(/\\\//g, '/') }));
    });
    Object.getOwnPropertyNames(window).forEach(function(k){
      if (/^(on|webkit|__notty)/.test(k)) return;
      try { var x = window[k]; if (x && typeof x === 'object' && x !== window) walk(x, 0) } catch(e) {}
    });
    return out;
  }
''';

/// Runs in the page: what photos and files stand there now, then a step down.
/// The answer is JSON: `first` (a page not looked at before), `fresh` (things
/// by numbers), `seq` (all that stand now, in order), `tall`, `end`, `next`,
/// `title`. [links]: pages of the site too.
String collecting({bool links = false}) =>
    "(function(){ var links = $links;\n$_items$_collect";
final collectScript = collecting();

const _collect = r'''
  var S = window.__nottyPhotos, A = window.__nottyArea, first = !S;
  if (!S || S.links !== links) { first = true; S = window.__nottyPhotos = {ids: {}, n: 0, links: links} }
  var only = A && A.box && A.box.isConnected ? A.box : null;
  var P = only ? null : pager(), turned = 0;
  function big(l){ return l.filter(function(i){ return i.t === 'p' && !i.d.p && (!i.d.w || i.d.w >= 450) }) }
  try { turned = +sessionStorage.getItem('__nottyTurn') || 0 } catch(e) {}
  function turn(d){
    var T = turner(P, d);
    if (!T) return false;
    try { sessionStorage.setItem('__nottyTurn', Date.now()) } catch(e) {}
    T();
    return true;
  }
  function alone(){
    var low = belows();
    return big(items(false)).filter(function(i){ return !low.some(function(b){ return b.compareDocumentPosition(i.e) & 4 }) }).length < 3;
  }
  // Opened in the middle of a chapter: from its first page on.
  if (S.rew === undefined) S.rew = !!P && P.k > 1 && Date.now() - turned > 20000 && alone() ? 0 : -1;
  if (S.rew >= 0) {
    if (P && P.k > 1 && S.rew++ < P.n + 9 && (S.same = S.rk === P.k ? (S.same || 0) + 1 : 0) < 4) {
      S.rk = P.k;
      if (turn(-1)) return JSON.stringify({first: first, fresh: {}, seq: [], tall: 0, end: false, turn: true, next: '', title: ''});
    }
    S.rew = -1; S.same = 0;
  }
  var fresh = {}, seq = [], now = items(links).filter(function(i){ return !only || only.contains(i.e) });
  now.forEach(function(i){
    if (!(i.id in S.ids)) { S.ids[i.id] = ++S.n; fresh[S.n] = i.d }
    seq.push(S.ids[i.id]);
  });
  // Of photos: the list each is in and whether the chapter is over there.
  var pics = now.filter(function(i){ return i.t === 'p' }), in_ = {}, under = [];
  var ends = belows().filter(function(b){
    return pics.filter(function(i){ return b.compareDocumentPosition(i.e) & 2 }).length > 2;
  });
  // A reader of one page at a time: what stands below it is not of it either.
  if (!ends.length && P && P.n > 1) ends = belows().filter(function(b){ return pics.some(function(i){ return b.compareDocumentPosition(i.e) & 2 }) });
  var of = groups(pics);
  of.forEach(function(g, k){ in_[S.ids[pics[k].id]] = g });
  // Words in the middle of the pages themselves end nothing.
  ends = ends.filter(function(b){
    var a = -1, z = -1;
    pics.forEach(function(i, k){ if (b.compareDocumentPosition(i.e) & 2) a = k; else if (z < 0 && b.compareDocumentPosition(i.e) & 4) z = k });
    if (a < 0 || z < 0 || of[a] !== of[z] || !of[a]) return true;
    var x = pics[a].e.getBoundingClientRect(), y = pics[z].e.getBoundingClientRect();
    return Math.min(y.width, y.height) < innerWidth * 0.8 || Math.abs(x.width - y.width) > x.width * 0.05;
  });
  pics.forEach(function(i){
    if (ends.some(function(b){ return b.compareDocumentPosition(i.e) & 4 && !(b.compareDocumentPosition(i.e) & 1) })) under.push(S.ids[i.id]);
  });
  // All pages seen so far, by their addresses.
  S.seen = S.seen || {};
  big(pics).forEach(function(i){ if (under.indexOf(S.ids[i.id]) < 0) S.seen[i.d.u.split(/[?#]/)[0]] = 1 });
  var told = said(S), have = Object.keys(S.seen).length;
  // Asked again only when something has come: the scripts may be long.
  if (!only && have && (!S.list || !S.list.length) && S.asked !== have) { S.asked = have; S.list = listed(S.seen) }
  if (S.list && S.list.length) have = Math.max(have, S.list.length);
  var box = scroller();
  var tall = box.scrollHeight, view = box.clientHeight || innerHeight;
  // It has not moved since the last step: a zoomed out page ends sooner
  // than its numbers say.
  var top = box.scrollTop, stuck = S.top === top;
  S.top = top;
  // A list of its own: no further than its end.
  var done = only && only.getBoundingClientRect().bottom <= innerHeight;
  var end = true;
  if (!S.back) {
    // No further than a screen: some pages come only when they are seen.
    if (!done) box.scrollTop = top + view * (S.slow ? 0.45 : 0.9);
    end = done || stuck || box.scrollTop + view >= box.scrollHeight - 4;
  }
  // Passed too fast to come: each is gone back to.
  if (end) {
    var late = null;
    if (S.sum !== S.n) { S.sum = S.n; S.vain = 0 } else if (S.back) S.vain++;
    if ((S.vain || 0) < 12 && (S.went = S.went || 0) < 400) every('img', function(e){
      if (late || e.__nottyV === S || e.naturalWidth || only && !only.contains(e) || outside(e) || !e.getClientRects().length) return;
      if (now.some(function(i){ return i.e === e })) return;
      if (e.loading === 'lazy' || Array.prototype.some.call(e.attributes, function(x){ return /^data-/.test(x.name) && x.value.length > 5 }) || /lazy/i.test(e.className)) late = e;
    });
    if (!late && pics.length && !(told > 2 && have >= told) && (S.vain || 0) < 12 && S.went < 400) {
      if (S.holed !== S.n) { S.holed = S.n; S.holes = holes(now, only) }
      late = S.holes.find(function(e){ return e.__nottyV !== S && e.isConnected && e.getClientRects().length && !now.some(function(i){ return e.contains(i.e) }) }) || null;
    }
    if (late) { late.__nottyV = S; S.went++; S.back = true; late.scrollIntoView({block: 'start'}); end = false }
    else if (S.back) { S.back = false; S.vain = 0; if (!done) box.scrollTop = box.scrollHeight; S.top = null }
  }
  var next = '', words = /^(next|next page|older( posts)?|следующая|следующая страница|вперёд|вперед|далее|дальше|›|»|→|>)\s*[›»→>]?$/i;
  var went = false;
  // «4 / 57»: until there are as many the page is asked for more. Up and down
  // at its end, then once more from the top, slower.
  if (end && !only && told > have && have > 0 && !(P && P.k < P.n && tall < view * 3)) {
    if (S.most !== have) { S.most = have; S.push = 0 }
    if ((S.push = (S.push || 0) + 1) === 12 && !S.slow) { S.slow = 1; S.push = 0; box.scrollTop = 0; S.top = null; end = false }
    else if (S.push < (S.slow ? 20 : 12)) {
      box.scrollTop = S.push % 2 ? Math.max(0, box.scrollHeight - view * 2) : box.scrollHeight;
      S.top = null; end = false;
    }
  }
  if (end && P && P.k < P.n) {
    S.pages = S.pages || {};
    var shown = big(pics).filter(function(i){ return under.indexOf(S.ids[i.id]) < 0 });
    shown.forEach(function(i){ S.pages[i.id] = 1 });
    // Of a reader of one page the next few may wait beside it.
    if ((shown.length < 3 || tall < view * 3 && shown.length < P.n) && Object.keys(S.pages).length < P.n && (S.flips = S.flips || 0) < 999) {
      // The picture of this page has to come first.
      if (S.turned === S.n && (S.idle = (S.idle || 0) + 1) < 8) end = false;
      else if ((S.same = S.pk === P.k ? (S.same || 0) + 1 : 0) < 3) {
        S.pk = P.k; S.turned = S.n; S.idle = 0; S.flips++;
        if (turn(1)) { went = true; end = false; S.top = null }
      }
    }
  }
  if (end) {
    var more = Array.prototype.find.call(document.querySelectorAll('button,[role=button],a[href="#"],a:not([href])'), function(b){
      return /^(показать|загрузить|смотреть) (ещё|еще|больше)|^(load|show|view) more/i.test((b.innerText || '').trim()) && b.offsetParent;
    });
    // The same one again and again brings nothing: left alone.
    if (more) {
      S.dry = S.at === S.n ? (S.dry || 0) + 1 : 0;
      S.at = S.n;
      if (S.dry < 3) { more.click(); end = false }
    }
    var l = document.querySelector('a[rel~=next],link[rel~=next]') ||
      Array.prototype.find.call(document.querySelectorAll('a[href]'), function(a){
        return words.test((a.innerText || a.getAttribute('aria-label') || a.title || '').trim());
      });
    if (l) { next = abs(l.getAttribute('href')); if (!web(next) || new URL(next).host !== location.host || next.split('#')[0] === location.href.split('#')[0]) next = '' }
  }
  var og = document.querySelector('meta[property="og:title"]'), h1 = document.querySelector('h1');
  return JSON.stringify({first: first, fresh: fresh, seq: seq, lists: in_, under: under, said: told, listed: S.list || [], ahead: ahead(), turn: went, tall: tall, end: end, next: next,
    title: ((h1 && h1.innerText.trim()) || (og && og.content) || document.title || '').split('\n')[0].slice(0, 200)});
})()
''';

/// «Участок»: touches on the page mark where to take from and up to where, or
/// one list, instead of opening anything. Runs with a word of what to do:
/// `range` and `block` begin it, `wide` takes the next bigger list, `top` goes
/// to its beginning, `rest` goes on from two marked to the last, `off` ends it, `say` only tells how it stands.
String areaScript(String act) =>
    "(function(){ var act = '$act';\n$_items$_area";

const _area = r'''
  var A = window.__nottyArea;
  if (act === 'off') {
    window.__nottyArea = null;
    document.querySelectorAll('.nottyIn,.nottyOut').forEach(function(e){ e.classList.remove('nottyIn', 'nottyOut') });
    return 'null';
  }
  function at(e){ return e.getBoundingClientRect().top + scroller().scrollTop }
  if (act === 'range' || act === 'block') {
    if (!document.getElementById('nottyStyle')) {
      var st = document.createElement('style');
      st.id = 'nottyStyle';
      st.textContent = '.nottyIn{outline:4px solid #f6d33c!important;outline-offset:-3px!important;border-radius:4px}' +
        '.nottyOut{opacity:.35!important}';
      (document.head || document.documentElement).appendChild(st);
    }
    A = window.__nottyArea = {mode: act, on: true, out: {}, from: null, to: null, box: null, kind: ''};
    if (!window.__nottyTaps) {
      window.__nottyTaps = 1;
      ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'touchstart', 'touchend'].forEach(function(n){
        window.addEventListener(n, function(e){ if (window.__nottyArea) e.stopImmediatePropagation() }, true);
      });
      window.addEventListener('click', function(e){
        var now = window.__nottyArea;
        // The app's own «Показать ещё» goes through.
        if (!now || !e.isTrusted) return;
        e.preventDefault(); e.stopImmediatePropagation();
        now.tap(e.target, e.clientX, e.clientY);
      }, true);
    }
  }
  if (!A) return 'null';
  // What the first touch was of, tells what is marked: photos and files,
  // buttons, or links of the same kind.
  function all(){
    var l = items(true);
    if (A.kind === 'l') return l.filter(function(i){ return i.t === 'l' && shape(i.d.u) === A.shape });
    if (A.kind === 'b') return l.filter(function(i){ return i.t === 'b' });
    if (A.kind) return l.filter(function(i){ return i.t === 'p' || i.t === 'f' });
    return l;
  }
  function near(l, e, x, y){
    function far(i){ var r = i.e.getBoundingClientRect(); return Math.max(r.top - y, y - r.bottom, 0) + Math.max(r.left - x, x - r.right, 0) }
    var hit = null;
    l.forEach(function(i){ if (i.es.some(function(x){ return x === e || x.contains(e) })) { if (!hit || hit.e.contains(i.e)) hit = i } });
    if (hit) return hit;
    for (var n = e; n && n !== document.body; n = n.parentElement) {
      var own = l.filter(function(i){ return n.contains(i.e) });
      if (!own.length) continue;
      if (own.length > 12) return null;
      own.sort(function(a, b){
        return far(a) - far(b);
      });
      // A cover far above is not what was touched.
      return far(own[0]) < 120 ? own[0] : null;
    }
    return null;
  }
  function count(e, l){ return l.filter(function(i){ return e.contains(i.e) }).length }
  function listOf(e, l){
    var c = e;
    while (c.parentElement && c !== document.body && count(c, l) < 3) c = c.parentElement;
    // Rows alike beside it are of the same list.
    while (c.parentElement && c !== document.body) {
      var like = Array.prototype.filter.call(c.parentElement.children, function(x){
        return x.tagName === c.tagName && x.className === c.className && count(x, l);
      });
      if (like.length < 2) break;
      c = c.parentElement;
    }
    return c;
  }
  function inside(l){
    if (A.box) return l.filter(function(i){ return A.box.contains(i.e) });
    if (!A.from) return [];
    var a = -1, b = -1;
    l.forEach(function(i, k){ if (i.id === A.from.id) a = k; if (i.id === A.to.id) b = k });
    // Long lists take away what is off the screen.
    var y = scroller().scrollTop;
    if (a < 0) a = A.from.top <= y ? 0 : l.length;
    if (b < 0) b = A.to.top >= y ? l.length - 1 : -1;
    return l.slice(a, b + 1);
  }
  function paint(){
    var l = A.kind ? all() : [], on = inside(l);
    document.querySelectorAll('.nottyIn,.nottyOut').forEach(function(e){ e.classList.remove('nottyIn', 'nottyOut') });
    on.forEach(function(i){ i.e.classList.add(A.out[i.id] ? 'nottyOut' : 'nottyIn') });
    return on.filter(function(i){ return !A.out[i.id] });
  }
  A.tap = function(e, x, y){
    var l = all(), i = near(l, e, x, y);
    A.miss = !i;
    if (!i) return;
    if (!A.kind) {
      A.kind = i.t; A.seed = i.id;
      if (i.t === 'l') A.shape = shape(i.d.u);
      l = all();
    }
    if (A.mode === 'block' && !A.box) {
      A.box = listOf(i.e, l);
    } else {
      var m = {id: i.id, top: at(i.e)}, on = inside(l).some(function(o){ return o.id === i.id });
      if (!A.from) { A.from = A.to = m; A.one = true }
      else if (on && !A.one) { if (A.out[i.id]) delete A.out[i.id]; else A.out[i.id] = 1 }
      else if (!A.box && !on) {
        var k = l.findIndex(function(o){ return o.id === i.id }), f = l.findIndex(function(o){ return o.id === A.from.id });
        if (f < 0 ? m.top < A.from.top : k < f) { A.from = m; A.up = true } else { A.to = m; A.up = false }
        A.one = false;
      }
    }
    paint();
  };
  if (act === 'wide' && A.box) {
    var l0 = all(), n0 = count(A.box, l0), c = A.box;
    while (c.parentElement && c !== document.body && count(c, l0) <= n0) c = c.parentElement;
    A.box = c;
  }
  // On from the second one the same way, to the last.
  if (act === 'rest' && A.from && !A.one) {
    if (A.up) A.from = {id: '', top: -1}; else A.to = {id: '', top: 1e12};
    A.rest = true;
  }
  if (act === 'top') {
    var bx = scroller(), to = A.box ? at(A.box) : A.from ? A.from.top : bx.scrollTop;
    bx.scrollTop = Math.max(0, to - innerHeight / 3);
    return 'null';
  }
  var on = paint();
  return JSON.stringify({mode: A.mode, begun: !!A.from || !!A.box, whole: !!A.box || (!!A.from && !A.one), miss: !!A.miss,
    rest: !!A.rest, seed: A.seed || '', n: on.length, l: A.kind === 'l', f: on.filter(function(i){ return i.t === 'f' || i.t === 'b' }).length, from: A.from ? A.from.id : '', to: A.to ? A.to.id : '', out: Object.keys(A.out)});
})()
''';

/// What kind of page it is, at a glance and without moving it: how many big
/// pictures and files stand there and where its links lead.
const sniffScript = "(function(){ var links = true;\n$_items$_sniff";

const _sniff = r'''
  var l = items(true);
  function of(t){ return l.filter(function(i){ return i.t === t }) }
  var h1 = document.querySelector('h1');
  return JSON.stringify({
    p: of('p').filter(function(i){ return !i.d.p && (i.d.w || 999) >= 450 }).length,
    f: of('f').length, b: of('b').length, ahead: ahead(),
    links: of('l').slice(0, 1500).map(function(i){ return i.d }),
    title: ((h1 && h1.innerText.trim()) || document.title || '').split('\n')[0].slice(0, 200)});
})()
''';

/// Touches the button «Скачать» that has the number [n].
String pressScript(int n) =>
    '''
(function(){
  var e = (window.__nottyBtn || {})[$n];
  if (!e || !e.isConnected) return 'null';
  e.scrollIntoView({block: 'center'});
  e.click();
  return '1';
})()
''';

/// What [sniffScript] saw.
class PageSniff {
  final int photos, files, buttons;
  final List<WebFile> links;
  final String title;
  final PageAhead ahead;
  const PageSniff(
    this.photos,
    this.files,
    this.buttons,
    this.links,
    this.title, [
    this.ahead = const PageAhead(),
  ]);

  static PageSniff? of(Object? said) {
    final j = _unwrapped(said);
    if (j is! Map || j['links'] is! List) return null;
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return PageSniff(
      n('p'),
      n('f'),
      n('b'),
      [for (final x in j['links'] as List) ?WebFile.fromJson(x)],
      tidyPageTitle('${j['title'] ?? ''}'),
      PageAhead.of(j['ahead']),
    );
  }
}

/// The next chapter, as its own page names it: an address or a button to
/// touch. [names]: all that the page calls itself.
class PageAhead {
  final String url;
  final int press;
  final List<String> names;

  /// Only counted from the address: such a page may not exist.
  final bool guess;
  const PageAhead({
    this.url = '',
    this.press = 0,
    this.names = const [],
    this.guess = false,
  });

  bool get any => url.isNotEmpty || press > 0;

  static PageAhead of(Object? j) => j is! Map
      ? const PageAhead()
      : PageAhead(
          url: isWebAddress('${j['u'] ?? ''}') ? '${j['u']}' : '',
          press: (j['b'] as num?)?.toInt() ?? 0,
          guess: j['g'] == 1,
          names: [
            for (final x in j['names'] as List? ?? const [])
              if ('$x'.trim().isNotEmpty) tidyPageTitle('$x'),
          ],
        );
}

/// Android gives a string wrapped into JSON once more.
Object? _unwrapped(Object? said) {
  var j = said;
  try {
    for (var i = 0; i < 3 && j is String; i++) {
      j = jsonDecode(j);
    }
  } catch (_) {
    return null;
  }
  return j;
}

/// One answer of [collectScript].
class PageLook {
  final bool first, end;

  /// [WebPhoto]s and [WebFile]s.
  final Map<int, Object> fresh;
  final List<int> seq;
  final int tall;

  /// Of photos by their numbers: the list each is in, and those that stand
  /// below «Понравилась глава?», «С этим читают».
  final Map<int, int> lists;
  final Set<int> under;

  /// How many pages the site itself says there are; 0 = it does not.
  final int said;
  final PageAhead ahead;

  /// Addresses of all pages, when the page carries the whole list.
  final List<String> listed;

  /// A page of a reader was turned just now.
  final bool turn;
  final String next, title;
  const PageLook({
    this.turn = false,
    this.ahead = const PageAhead(),
    this.lists = const {},
    this.under = const {},
    this.said = 0,
    this.listed = const [],
    required this.first,
    required this.end,
    required this.fresh,
    required this.seq,
    required this.tall,
    required this.next,
    required this.title,
  });

  static PageLook? of(Object? said) {
    final j = _unwrapped(said);
    if (j is! Map) return null;
    return PageLook(
      first: j['first'] == true,
      end: j['end'] == true,
      fresh: {
        if (j['fresh'] case final Map m)
          for (final e in m.entries)
            if (int.tryParse('${e.key}') case final int n)
              n: ?switch (e.value) {
                {'y': 'f' || 'l'} => WebFile.fromJson(e.value),
                _ => WebPhoto.fromJson(e.value),
              },
      },
      seq: [
        for (final x in j['seq'] as List? ?? const [])
          if (x is num) x.toInt(),
      ],
      tall: (j['tall'] as num?)?.toInt() ?? 0,
      lists: {
        if (j['lists'] case final Map m)
          for (final e in m.entries)
            if ((int.tryParse('${e.key}'), e.value) case (
              final int n,
              final num g,
            ))
              n: g.toInt(),
      },
      under: {
        for (final x in j['under'] as List? ?? const [])
          if (x is num) x.toInt(),
      },
      said: (j['said'] as num?)?.toInt() ?? 0,
      ahead: PageAhead.of(j['ahead']),
      listed: [
        for (final x in j['listed'] as List? ?? const [])
          if (isWebAddress('$x')) '$x',
      ],
      turn: j['turn'] == true,
      next: '${j['next'] ?? ''}',
      title: '${j['title'] ?? ''}'.trim(),
    );
  }
}

/// Before a gathering: nothing of the one before, and from the beginning of
/// the page; a part that is marked goes on with `areaScript('top')`.
const startScript = r'''
(function(){
  window.__nottyPhotos = null;
  (document.scrollingElement || document.documentElement).scrollTop = 0;
  return 'null';
})()
''';

/// How the marked part of a page stands.
class WebArea {
  /// One list and not «from here to there».
  final bool block;

  /// Something is marked; [whole]: all that is needed is.
  final bool begun, whole;

  /// To the last one, however far it is.
  final bool rest;

  /// The last touch was of nothing that can be taken.
  final bool miss;

  /// All and, of them, files.
  final int count, files;

  /// Links are marked and not things; [seed]: the one touched first.
  final bool links;
  final String seed;
  final String from, to;
  final Set<String> out;
  const WebArea({
    this.block = false,
    this.begun = false,
    this.whole = false,
    this.rest = false,
    this.miss = false,
    this.count = 0,
    this.files = 0,
    this.links = false,
    this.seed = '',
    this.from = '',
    this.to = '',
    this.out = const {},
  });

  /// «60», of two kinds «файлов 30, фото 30».
  String get words => links
      ? 'ссылок $count'
      : files > 0 && files < count
      ? 'файлов $files, фото ${count - files}'
      : '$count';

  /// Null: nothing is being marked there.
  static WebArea? of(Object? said) {
    final j = _unwrapped(said);
    if (j is! Map || j['mode'] == null) return null;
    return WebArea(
      block: j['mode'] == 'block',
      begun: j['begun'] == true,
      whole: j['whole'] == true,
      rest: j['rest'] == true,
      miss: j['miss'] == true,
      count: (j['n'] as num?)?.toInt() ?? 0,
      files: (j['f'] as num?)?.toInt() ?? 0,
      links: j['l'] == true,
      seed: '${j['seed'] ?? ''}',
      from: '${j['from'] ?? ''}',
      to: '${j['to'] ?? ''}',
      out: {for (final x in j['out'] as List? ?? const []) '$x'},
    );
  }
}

/// Photos and files gathered step by step, in the order they stand on the page even
/// when some came later than those after them.
class WebGathering {
  final _order = <Object>[];
  final _byKey = <String>{};
  var _ids = <int, String>{};
  String title = '';

  final _lists = <String, int>{};
  final _under = <String>{};

  /// How many pages the site says there are.
  int said = 0;
  PageAhead ahead = const PageAhead();

  /// All pages by the page's own list; empty = it has none.
  List<String> listed = const [];

  /// The user marked from where to where: nothing to guess.
  bool marked = false;

  /// The list [p] is in, by its number; 0 = none.
  int listOf(WebPhoto p) => _lists[idOf(p)] ?? 0;

  /// It stands below the end of the chapter.
  bool under(WebPhoto p) => _under.contains(idOf(p));

  List<WebPhoto> get photos => List.unmodifiable(_order.whereType<WebPhoto>());

  /// Photos and files, without links.
  int get things => _order.where((x) => x is! WebFile || !x.page).length;

  /// Files of the page, without pages to look for them on ([pages]).
  List<WebFile> get files => [
    for (final f in _order.whereType<WebFile>())
      if (!f.page) f,
  ];
  List<WebFile> get pages => [
    for (final f in _order.whereType<WebFile>())
      if (f.page) f,
  ];
  int get length => _order.length;

  /// «p…» a photo, «f…» a file, «l…» a page: as the page itself calls them.
  static String idOf(Object x) => switch (x) {
    WebPhoto() => 'p${x.key}',
    WebFile(press: > 0) => 'b${x.press}',
    WebFile(page: true) => 'l${x.url.split('#').first}',
    WebFile() => 'f${x.url.split('#').first}',
    _ => '',
  };
  bool has(String id) => _byKey.contains(id);

  /// Only what stands from one to the other, both with them, without [out].
  void cut(WebArea a) {
    marked = true;
    if (!a.block) {
      var i = _order.indexWhere((x) => idOf(x) == a.from);
      var j = _order.indexWhere((x) => idOf(x) == a.to);
      if (i >= 0 && j >= 0 && i > j) (i, j) = (j, i);
      // Only the first is marked: up to the end.
      if (j >= 0 && a.whole) _order.removeRange(j + 1, _order.length);
      if (i > 0) _order.removeRange(0, i);
    }
    // Of the same kind as the first touched.
    final seed = a.seed.isEmpty ? '' : a.seed[0];
    final like = seed == 'l' ? pageShape(a.seed.substring(1)) : '';
    _order.removeWhere(
      (x) =>
          a.out.contains(idOf(x)) ||
          switch (seed) {
            '' => false,
            'l' => x is! WebFile || !x.page || pageShape(x.url) != like,
            'b' => x is! WebFile || x.press == 0,
            _ => x is WebFile && (x.page || x.press > 0),
          },
    );
    _byKey
      ..clear()
      ..addAll(_order.map(idOf));
  }

  /// True = something new.
  bool take(PageLook l) {
    if (l.first) _ids = {};
    // Before the photos the page may still be called otherwise.
    final t = tidyPageTitle(l.title);
    if (title.isEmpty || _order.isEmpty && t.isNotEmpty) title = t;
    final by = <String, Object>{};
    for (final e in l.fresh.entries) {
      final id = idOf(e.value);
      _ids[e.key] = id;
      by[id] = e.value;
    }
    final line = [for (final id in l.seq) ?_ids[id]];
    for (final e in l.lists.entries) {
      if (_ids[e.key] case final id?) _lists[id] = e.value;
    }
    for (final n in l.seq) {
      final id = _ids[n];
      if (id == null) continue;
      l.under.contains(n) ? _under.add(id) : _under.remove(id);
    }
    said = math.max(said, l.said);
    if (l.listed.length > listed.length) listed = l.listed;
    if (l.ahead.any || l.ahead.names.isNotEmpty) ahead = l.ahead;
    // After the one it stands behind; before the first known one if there
    // is none; else at the end.
    int at(String id) => _order.indexWhere((x) => idOf(x) == id);
    final known = line.indexWhere(_byKey.contains);
    var cursor = known > 0 ? at(line[known]) : _order.length;
    var got = false;
    for (final key in line) {
      if (_byKey.contains(key)) {
        cursor = at(key) + 1;
        continue;
      }
      final p = by[key];
      if (p == null) continue;
      _order.insert(cursor++, p);
      _byKey.add(key);
      got = true;
    }
    // Those that stand there now are in the order they stand in, whatever
    // it seemed before.
    final want = [...line.where(_byKey.contains)];
    final own = want.toSet();
    final by2 = {for (final x in _order) idOf(x): x};
    if (own.length == want.length) {
      var k = 0;
      for (var i = 0; i < _order.length; i++) {
        if (own.contains(idOf(_order[i]))) _order[i] = by2[want[k++]]!;
      }
    }
    return got;
  }
}

/// Those that are not of the album: an author's portrait and a banner among
/// photos that all lead to pages of their own.
Set<String> besideAlbum(List<WebPhoto> l) {
  final own = l.where((p) => p.page != null).length;
  if (own < 5 || own < l.length * 0.8) return const {};
  return {
    for (final p in l)
      if (p.page == null) p.key,
  };
}

/// «Альбом «Море» | ВКонтакте» → «Альбом «Море»».
String tidyPageTitle(String s) => s
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceFirst(
      RegExp(
        r'\s*[|–—-]\s*(ВКонтакте|VK|VK\.com|Pinterest|Tumblr|Flickr)\s*$',
        caseSensitive: false,
      ),
      '',
    )
    // The site's name alone or «Photos», as a page still opening is called,
    // says nothing of the album.
    .replaceFirst(
      RegExp(
        r'^\s*(ВКонтакте|VK|VK\.com|Photos?|Photo albums?|Albums?|Gallery|'
        r'Фото|Фотографии|Фотоальбомы?|Альбомы?|Галерея|Loading\S*|'
        r'Загрузка\S*)\s*$',
        caseSensitive: false,
      ),
      '',
    )
    .trim();

/// The same page drawn for a phone, where the site has one: the wide one
/// comes out tiny.
String phoneAddress(String url) => url.replaceFirst(
  RegExp(r'^https?://(www\.)?vk\.(com|ru)(?=/|$)', caseSensitive: false),
  'https://m.vk.com',
);

/// Where a bigger copy of [url] usually lies, the best first, [url] itself
/// last. Only addresses the sites give openly for the same picture.
List<String> biggerOf(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return [url];
  final out = <String>[];
  final h = u.host;
  String without(Set<String> drop) {
    final q = [
      for (final p in u.query.split('&'))
        if (p.isNotEmpty && !drop.contains(p.split('=').first)) p,
    ];
    return '${url.split('?').first}${q.isEmpty ? '' : '?${q.join('&')}'}';
  }

  if (h.endsWith('vkuserphoto.ru') ||
      h.endsWith('userapi.com') ||
      h.endsWith('vk-cdn.net')) {
    // `as` lists the sizes there are, `cs` asks for one: without it comes
    // the biggest. The rest is signed and stays as it is.
    if (u.queryParameters.containsKey('as')) out.add(without({'cs'}));
  } else if (h == 'pbs.twimg.com' && u.path.startsWith('/media/')) {
    final f = u.queryParameters['format'];
    out.add(
      f == null
          ? '${url.split('?').first.split(RegExp(r':\w+$')).first}?name=orig'
          : '${url.split('?').first}?format=$f&name=orig',
    );
  } else if (h.endsWith('pinimg.com')) {
    out.add(
      url.replaceFirst(
        RegExp(r'pinimg\.com/\d+x\d*(_RS)?/'),
        'pinimg.com/originals/',
      ),
    );
    out.add(
      url.replaceFirst(
        RegExp(r'pinimg\.com/\d+x\d*(_RS)?/'),
        'pinimg.com/736x/',
      ),
    );
  } else if (h.endsWith('bp.blogspot.com') ||
      h.endsWith('blogger.googleusercontent.com')) {
    out.add(url.replaceFirst(RegExp(r'/[swh]\d+[^/]*/(?=[^/]+$)'), '/s0/'));
  } else if (h.endsWith('.wikimedia.org') && u.path.contains('/thumb/')) {
    final l = url.split('?').first.split('/')..removeLast();
    out.add(
      l
          .join('/')
          .replaceFirst('/thumb/', '/')
          .replaceFirst('://thumb.wikimedia', '://upload.wikimedia'),
    );
  } else if (u.path.contains('/wp-content/uploads/')) {
    out.add(url.replaceFirst(RegExp(r'-\d+x\d+(?=\.\w+($|\?))'), ''));
  }
  return {...out.where(isWebAddress), url}.toList();
}

/// A copy of [url] just big enough for a tile, when the site has one.
String smallerOf(String url) {
  return RegExp(r'[?&]as=').hasMatch(url) && RegExp(r'[?&]cs=').hasMatch(url)
      ? url.replaceFirst(RegExp(r'(?<=[?&]cs=)\d+x\d+'), '360x0')
      : url;
}

/// The photo a page of its own shows: what it tells other sites about, else
/// the picture linked to its own file, else the biggest by its numbers.
String? photoOnPage(String text, String base) {
  final d = html.parse(text);
  final at = Uri.parse(base);
  String? web(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    final u = at.resolve(s.trim()).toString();
    return isWebAddress(u) ? u : null;
  }

  final file = RegExp(
    r'\.(jpe?g|jfif|png|webp|gif|avif|heic|heif|bmp|tiff?)([?#]|$)',
    caseSensitive: false,
  );
  for (final a in d.querySelectorAll('a[href]')) {
    final href = a.attributes['href']!;
    if (file.hasMatch(href) && a.querySelector('img') != null) {
      return web(href);
    }
  }
  final img = d.querySelector(
    '#image,#img,img.full,img.fullsize,img.main-image,figure img',
  );
  if (web(img?.attributes['src']) case final s?) return s;
  for (final q in const [
    'meta[property="og:image:secure_url"]',
    'meta[property="og:image"]',
    'meta[name="twitter:image"]',
  ]) {
    if (web(d.querySelector(q)?.attributes['content']) case final s?) return s;
  }
  String? best;
  var most = 0;
  for (final i in d.querySelectorAll('img[src]')) {
    final w = int.tryParse(i.attributes['width'] ?? '') ?? 0;
    final h = int.tryParse(i.attributes['height'] ?? '') ?? 0;
    if (math.min(w, h) >= 300 && w * h > most) {
      most = w * h;
      best = web(i.attributes['src']);
    }
  }
  return best;
}

/// The ending of a picture by its first bytes; null = no picture came (a
/// page with an excuse, a player).
String? pictureEnding(Uint8List b) {
  bool at(int from, List<int> l) {
    if (b.length < from + l.length) return false;
    for (var i = 0; i < l.length; i++) {
      if (b[from + i] != l[i]) return false;
    }
    return true;
  }

  if (at(0, const [0xff, 0xd8, 0xff])) return '.jpg';
  if (at(0, const [0x89, 0x50, 0x4e, 0x47])) return '.png';
  if (at(0, ascii.encode('GIF8'))) return '.gif';
  if (at(0, ascii.encode('RIFF')) && at(8, ascii.encode('WEBP'))) {
    return '.webp';
  }
  if (isAvif(b)) return '.avif';
  if (at(4, ascii.encode('ftyphei')) || at(4, ascii.encode('ftypmif1'))) {
    return '.heic';
  }
  if (at(0, ascii.encode('BM')) && b.length > 100) return '.bmp';
  if (at(0, const [0x49, 0x49, 0x2A, 0]) ||
      at(0, const [0x4D, 0x4D, 0, 0x2A])) {
    return '.tif';
  }
  return null;
}
