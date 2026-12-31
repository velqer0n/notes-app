/// Photos of a web page the user has opened: which they are, in what order,
/// where the biggest copy of each lies. Only what the page itself shows.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/avif.dart';

import 'package:html/parser.dart' as html;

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
    if (!isWebAddress(url) || key.isEmpty) return null;
    final thumb = '${j['t'] ?? ''}', page = '${j['p'] ?? ''}';
    return WebPhoto(
      key: key,
      url: url,
      thumb: isWebAddress(thumb) ? thumb : url,
      page: isWebAddress(page) ? page : null,
      width: (j['w'] as num?)?.toInt() ?? 0,
      height: (j['h'] as num?)?.toInt() ?? 0,
    );
  }
}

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

/// Runs in the page: what photos stand there now, then a step down. The
/// answer is JSON: `first` (a page not looked at before), `fresh` (photos by
/// numbers), `seq` (all that stand now, in order), `tall`, `end`, `next`,
/// `title`.
const collectScript = r'''
(function(){
  var S = window.__nottyPhotos, first = !S;
  if (!S) S = window.__nottyPhotos = {ids: {}, n: 0};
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
  function outside(e){ return !!e.closest('header,nav,footer,[role=banner],[role=navigation]') }
  var fresh = {}, seq = [], here = {};
  function add(e, src, better, w, h){
    src = abs(src);
    if (!web(src) || /\.svg([?#]|$)/i.test(src)) return;
    var r = e.getBoundingClientRect();
    var sw = Math.max(r.width, 0), sh = Math.max(r.height, 0);
    if (Math.min(sw, sh) < 80 || outside(e)) return;
    if (w && h && Math.min(w, h) < 100) return;
    if (sw < 200 && parseFloat(getComputedStyle(e).borderTopLeftRadius) >= sw / 2 - 1) return;
    var a = e.closest('a[href]'), href = a ? abs(a.getAttribute('href')) : '', page = '';
    better = better ? abs(better) : '';
    if (web(href)) {
      if (file.test(href) && !/\/(wiki|File:)/i.test(href)) better = href;
      else if (href.split('#')[0] !== location.href.split('#')[0]) page = href;
    }
    var url = web(better) ? better : src;
    // Several photos in one link are told apart by their own addresses.
    var one = page && a.querySelectorAll('img').length < 2;
    var key = one ? page.split('#')[0].split('?')[0] : url.split('#')[0].split('?')[0];
    if (one && page.indexOf('?') > 0 && !/\/photo-?\d/.test(page)) key = page.split('#')[0];
    // One photo, whichever of the site's addresses it was opened by.
    key = key.replace(/^https?:\/\/(m\.|www\.)?vk\.(com|ru)\//, 'https://vk.com/');
    if (here[key]) return;
    here[key] = 1;
    if (!(key in S.ids)) {
      S.ids[key] = ++S.n;
      fresh[S.n] = {k: key, u: url, t: src, p: page, w: w || 0, h: h || 0};
    }
    seq.push(S.ids[key]);
  }
  document.querySelectorAll('img,[style*="background-image"]').forEach(function(e){
    if (e.tagName !== 'IMG') {
      var m = /url\(["']?([^"')]+)/.exec(e.style.backgroundImage || '');
      if (m) add(e, m[1], e.getAttribute('data-src') || '');
      return;
    }
    var d = e.dataset, set = biggest(e.srcset);
    var pic = e.closest('picture');
    if (!set && pic) { var q = pic.querySelector('source[srcset]'); if (q) set = biggest(q.srcset) }
    var better = d.full || d.original || d.largeFile || d.origFile || d.zoomImage || d.large || set || d.src || d.lazySrc || '';
    var src = e.currentSrc || e.src || better;
    if (/^data:/.test(src)) src = better;
    // Not come yet: looked at again after the next step.
    if (!src || (!e.complete && !e.naturalWidth && !better && !e.getAttribute('src'))) return;
    add(e, src, better, e.naturalWidth, e.naturalHeight);
  });
  var box = document.scrollingElement || document.documentElement, area = 0;
  if (box.scrollHeight <= innerHeight + 50) {
    document.querySelectorAll('main,div,section,ul').forEach(function(x){
      if (x.scrollHeight > x.clientHeight + 200 && x.clientHeight * x.clientWidth > area &&
          /auto|scroll|overlay/.test(getComputedStyle(x).overflowY)) { area = x.clientHeight * x.clientWidth; box = x }
    });
  }
  var tall = box.scrollHeight, view = box.clientHeight || innerHeight;
  // It has not moved since the last step: a zoomed out page ends sooner
  // than its numbers say.
  var top = box.scrollTop, stuck = S.top === top;
  S.top = top;
  box.scrollTop = top + view * 1.5;
  var end = stuck || box.scrollTop + view >= box.scrollHeight - 4;
  var next = '', words = /^(next|next page|older( posts)?|следующая|следующая страница|вперёд|вперед|далее|дальше|›|»|→|>)\s*[›»→>]?$/i;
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
  return JSON.stringify({first: first, fresh: fresh, seq: seq, tall: tall, end: end, next: next,
    title: ((h1 && h1.innerText.trim()) || (og && og.content) || document.title || '').split('\n')[0].slice(0, 200)});
})()
''';

/// One answer of [collectScript].
class PageLook {
  final bool first, end;
  final Map<int, WebPhoto> fresh;
  final List<int> seq;
  final int tall;
  final String next, title;
  const PageLook({
    required this.first,
    required this.end,
    required this.fresh,
    required this.seq,
    required this.tall,
    required this.next,
    required this.title,
  });

  /// Android gives a string wrapped into JSON once more.
  static PageLook? of(Object? said) {
    var j = said;
    try {
      for (var i = 0; i < 3 && j is String; i++) {
        j = jsonDecode(j);
      }
    } catch (_) {
      return null;
    }
    if (j is! Map) return null;
    return PageLook(
      first: j['first'] == true,
      end: j['end'] == true,
      fresh: {
        if (j['fresh'] case final Map m)
          for (final e in m.entries)
            if (int.tryParse('${e.key}') case final int n)
              n: ?WebPhoto.fromJson(e.value),
      },
      seq: [
        for (final x in j['seq'] as List? ?? const [])
          if (x is num) x.toInt(),
      ],
      tall: (j['tall'] as num?)?.toInt() ?? 0,
      next: '${j['next'] ?? ''}',
      title: '${j['title'] ?? ''}'.trim(),
    );
  }
}

/// Photos gathered step by step, in the order they stand on the page even
/// when some came later than those after them.
class WebGathering {
  final _order = <WebPhoto>[];
  final _byKey = <String>{};
  var _ids = <int, String>{};
  String title = '';

  List<WebPhoto> get photos => List.unmodifiable(_order);
  int get length => _order.length;

  /// True = something new.
  bool take(PageLook l) {
    if (l.first) _ids = {};
    // Before the photos the page may still be called otherwise.
    final t = tidyPageTitle(l.title);
    if (title.isEmpty || _order.isEmpty && t.isNotEmpty) title = t;
    final by = <String, WebPhoto>{};
    for (final e in l.fresh.entries) {
      _ids[e.key] = e.value.key;
      by[e.value.key] = e.value;
    }
    final line = [for (final id in l.seq) ?_ids[id]];
    // After the one it stands behind; before the first known one if there
    // is none; else at the end.
    int at(String key) => _order.indexWhere((p) => p.key == key);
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
