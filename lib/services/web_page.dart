/// A site opened inside the app, in Android's own browser window: the user
/// signs in there as in any browser, the app never sees the password.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../data/web_files.dart';
import '../data/web_ways.dart';
import 'net_gate.dart';

abstract class WebPage {
  /// Where it is now, and how much of it has come (100 = all).
  final address = ValueNotifier<String>('');
  final loaded = ValueNotifier<int>(100);

  /// What the site would like to open and may not without the user.
  final wish = ValueNotifier<WebWish?>(null);

  /// The user says yes to [wish]; a page opens here, an app must be opened by
  /// who asks.
  Future<void> allow(WebWish w) async {
    wish.value = null;
    if (!w.app && !w.file) await open(w.url);
  }

  Widget view();
  Future<void> open(String url);
  Future<void> reload();

  /// False = nowhere to go back to.
  Future<bool> back();
  Future<Object?> run(String script);

  /// How the browser calls itself: pictures are asked for in the same name.
  Future<String> agent();

  /// Signed in nowhere any more.
  Future<void> forget();

  /// Work that still takes pictures out of it: it goes only after that.
  var _holds = 0;
  var _left = false;
  var gone = false;
  void hold() => _holds++;
  void release() {
    if (--_holds <= 0 && _left && !gone) dispose();
  }

  /// Nobody looks at it any more.
  void leave() {
    _left = true;
    if (_holds <= 0 && !gone) dispose();
  }

  var _asks = 0;
  Future<Object?> _said(String js) async {
    Object? j = await run(js).timeout(const Duration(seconds: 20));
    for (var i = 0; i < 3 && j is String && j.startsWith(RegExp('["{]')); i++) {
      j = jsonDecode(j);
    }
    return j;
  }

  /// What the page itself has at [url], as the browser shows it: for pictures
  /// and files no one else is given. Null = it cannot be taken. [put] gets
  /// it piece by piece.
  Future<bool> take(
    String url,
    FutureOr<void> Function(Uint8List part, int all) put, {
    bool Function()? stopped,
  }) async {
    if (gone) return false;
    final id = ++_asks;
    try {
      await run(_takeScript(id, url));
      var all = -1;
      for (var i = 0; i < 300 && all < 0; i++) {
        if (gone || (stopped?.call() ?? false)) return false;
        final a = await _said(
          '(function(){ var o = (window.__nottyB || {})[$id]; '
          'return JSON.stringify(o ? {s: o.s, n: o.n || 0} : {s: 2}) })()',
        );
        if (a is! Map || a['s'] == 2) return false;
        if (a['s'] == 1) {
          all = (a['n'] as num).toInt();
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      if (all <= 0) return false;
      const piece = 600 * 1024;
      for (var at = 0; at < all; at += piece) {
        var got = '';
        for (var i = 0; i < 200 && got.isEmpty; i++) {
          if (gone || (stopped?.call() ?? false)) return false;
          got = '${await _said(_pieceScript(id, at, piece)) ?? ''}';
          if (got == 'null') return false;
          if (got.isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
        }
        if (got.isEmpty) return false;
        await put(base64Decode(got), all);
      }
      return true;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      // Another page has come, or it does not allow it.
      return false;
    } finally {
      if (!gone) {
        unawaited(
          run(
            '(function(){ if (window.__nottyB) delete window.__nottyB[$id]; '
            'return "null" })()',
          ).then((_) {}, onError: (_) {}),
        );
      }
    }
  }

  /// [take] for a picture, whole.
  Future<Uint8List?> picture(String url, {bool Function()? stopped}) async {
    final b = BytesBuilder(copy: false);
    return await take(url, (x, _) => b.add(x), stopped: stopped) && b.length > 0
        ? b.takeBytes()
        : null;
  }

  static String _takeScript(int id, String url) =>
      '''
(function(){
  var u = ${jsonEncode(url)}, o = (window.__nottyB = window.__nottyB || {})[$id] = {s: 0};
  var own = window.__nottyOwn && window.__nottyOwn.of[u];
  function done(b){ o.b = b; o.n = b.size; o.s = 1 }
  // Shown but not to be asked for again: drawn as it stands.
  function drawn(){
    try {
      var i = Array.prototype.find.call(document.images, function(x){ return (x.currentSrc === u || x.src === u) && x.naturalWidth });
      if (!i) { o.s = 2; return }
      var c = document.createElement('canvas');
      c.width = i.naturalWidth; c.height = i.naturalHeight;
      c.getContext('2d').drawImage(i, 0, 0);
      c.toBlob(function(b){ b ? done(b) : o.s = 2 }, 'image/png');
    } catch(e) { o.s = 2 }
  }
  var made = window.__nottyMade && window.__nottyMade[u];
  if (made) { done(made); return 'null' }
  function get(x){ return fetch(own || u, x).then(function(r){ if (!r.ok) throw 0; return r.blob() }) }
  get({}).catch(function(){ return get({credentials: 'include'}) }).then(done).catch(drawn);
  return 'null';
})()
''';

  static String _pieceScript(int id, int from, int size) =>
      '''
(function(){
  var o = (window.__nottyB || {})[$id];
  if (!o) return 'null';
  if (o.k === $from) return o.p || '';
  o.k = $from; o.p = '';
  var r = new FileReader();
  r.onload = function(){ o.p = r.result.slice(r.result.indexOf(',') + 1) };
  r.onerror = function(){ o.p = 'null' };
  r.readAsDataURL(o.b.slice($from, ${from + size}));
  return '';
})()
''';

  /// The name the page gave to a file it made itself, '' = none.
  Future<String> nameOf(String url) async {
    try {
      final j = await _said(
        '(function(){ return (window.__nottyNames || {})[${jsonEncode(url)}] || "" })()',
      );
      return j == null || j == 'null' ? '' : '$j';
    } catch (_) {
      return '';
    }
  }

  void dispose() {
    gone = true;
    address.dispose();
    loaded.dispose();
    wish.dispose();
  }
}

/// What a site answered to a request for a file.
class WebAnswer {
  final int status;
  final Uint8List bytes;

  /// Seconds to wait when asked to come later (429).
  final int wait;
  const WebAnswer(this.status, this.bytes, {this.wait = 0});
  bool get ok => status == 200;
}

/// What came where a file was asked for.
class WebSaved {
  final int status;

  /// Seconds to wait when asked to come later (429).
  final int wait;

  /// The name the site gave, '' = none; [url]: where it lay in the end.
  final String name, url;

  /// Not a file but a page: its text.
  final String? page;
  const WebSaved(
    this.status, {
    this.wait = 0,
    this.name = '',
    this.url = '',
    this.page,
  });
  bool get ok => status == 200 && page == null;
}

class AndroidWebPage extends WebPage {
  final _c = WebViewController();

  /// Sites the user went to.
  final _been = <String>{};
  var _settled = false;

  /// Remembers the link that was touched, and the files the page makes
  /// itself: it forgets them as soon as they are given.
  static const _links = '''
if (!window.__nottyLinks) { window.__nottyLinks = 1;
  (function(){
    var made = window.__nottyMade = {}, names = window.__nottyNames = {}, line = [];
    var make = URL.createObjectURL;
    URL.createObjectURL = function(b){
      var u = make.call(URL, b);
      if (b instanceof Blob && !/^(image|video|audio|text)/.test(b.type)) {
        made[u] = b; line.push(u);
        if (line.length > 3) delete made[line.shift()];
      }
      return u;
    };
    var click = HTMLAnchorElement.prototype.click;
    HTMLAnchorElement.prototype.click = function(){ if (this.download) names[this.href] = this.download; return click.call(this) };
    document.addEventListener('click', function(e){
      var a = e.target.closest && e.target.closest('a[download]');
      if (a && a.download) names[a.href] = a.download;
    }, true);
  })();
  document.addEventListener('click', function(e){
    var a = e.isTrusted && e.target.closest && e.target.closest('a[href]');
    window.__nottyLink = a ? a.href : '';
    setTimeout(function(){ window.__nottyLink = '' }, 3000);
  }, true); }''';

  /// A file the browser cannot show comes here once more each time it is let
  /// go: asked for over and over it would never end.
  var _last = '';
  var _times = 0;
  bool _isFile(String url) {
    _times = url == _last ? _times + 1 : 1;
    _last = url;
    final kind = WebFile(url: url, name: nameInAddress(url)).kind;
    return _times > 2 ||
        url.startsWith('blob:') ||
        kind == WebFileKind.archive ||
        kind == WebFileKind.pdf ||
        kind == WebFileKind.book;
  }

  Future<NavigationDecision> _ask(NavigationRequest r) async {
    if (!r.isMainFrame) return NavigationDecision.navigate;
    if (_isFile(r.url)) {
      _times = 0;
      _last = '';
      if (!gone) wish.value = WebWish(r.url, file: true);
      return NavigationDecision.prevent;
    }
    if (WebWish.appIn(r.url) case final w?) {
      if (!gone) wish.value = w;
      return NavigationDecision.prevent;
    }
    if (!RegExp('^(https?|about|data|blob):').hasMatch(r.url) || !_may(r.url)) {
      return NavigationDecision.prevent;
    }
    var link = '';
    if (!mayLead(address.value, r.url, been: _been, settled: _settled)) {
      try {
        link =
            '${await _c.runJavaScriptReturningResult("window.__nottyLink||''").timeout(const Duration(milliseconds: 500))}'
                .replaceAll('"', '');
      } catch (_) {
        // The page does not say: then it is asked about.
      }
      if (gone) return NavigationDecision.prevent;
      if (!mayLead(address.value, r.url, link: link, been: _been)) {
        wish.value = WebWish(r.url);
        return NavigationDecision.prevent;
      }
    }
    return NavigationDecision.navigate;
  }

  void _here(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isNotEmpty) _been.add(siteOf(host));
  }

  AndroidWebPage() {
    NetGate.instance.addListener(_gate);
    unawaited(_c.setJavaScriptMode(JavaScriptMode.unrestricted));
    unawaited(
      _c.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (n) {
            if (gone) return;
            loaded.value = n;
            // Adverts do not wait for the last picture.
            if (n > 50) unawaited(_c.runJavaScript(_links).catchError((_) {}));
          },
          onUrlChange: (u) {
            if (gone) return;
            address.value = u.url ?? '';
            _here(address.value);
          },
          onPageFinished: (u) {
            if (gone) return;
            _times = 0;
            address.value = u;
            loaded.value = 100;
            _settled = true;
            _here(u);
          },
          // No other apps («vk://…») and no foreign sites behind the user's
          // back: those are asked about.
          onNavigationRequest: _ask,
        ),
      ),
    );
    final cookies = WebViewCookieManager().platform;
    final own = _c.platform;
    // One sign-in often goes over two addresses of a site (id.… and m.…).
    if (cookies is AndroidWebViewCookieManager &&
        own is AndroidWebViewController) {
      unawaited(cookies.setAcceptThirdPartyCookies(own, true));
    }
  }

  /// The page is a browser of its own: asked for at its door, not at each
  /// picture.
  static bool _may(String url) {
    final u = Uri.tryParse(url);
    if (u == null || !u.isScheme('http') && !u.isScheme('https')) return true;
    try {
      NetGate.instance.ask(u.host);
      return true;
    } on OfflineException {
      return false;
    }
  }

  void _gate() {
    if (NetGate.instance.closed && !gone) {
      unawaited(_c.loadRequest(Uri.parse('about:blank')));
    }
  }

  @override
  Widget view() => WebViewWidget(controller: _c);
  @override
  Future<void> open(String url) async {
    if (!_may(url)) return;
    wish.value = null;
    _settled = false;
    _here(url);
    await _c.loadRequest(Uri.parse(url));
  }

  @override
  Future<void> reload() async {
    if (_may(address.value)) await _c.reload();
  }

  @override
  Future<bool> back() async {
    if (!await _c.canGoBack()) return false;
    await _c.goBack();
    return true;
  }

  @override
  Future<Object?> run(String script) => _c.runJavaScriptReturningResult(script);
  @override
  Future<String> agent() async => await _c.getUserAgent() ?? '';
  @override
  Future<void> forget() async {
    await WebViewCookieManager().clearCookies();
    await _c.clearLocalStorage();
    await _c.clearCache();
  }

  @override
  void dispose() {
    NetGate.instance.removeListener(_gate);
    // Nothing goes on playing or loading behind.
    gone = true;
    unawaited(_c.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
    super.dispose();
  }
}

/// The cookies the browser would send to [url].
Future<String> browserCookies(Uri url) async {
  final m = WebViewCookieManager().platform;
  if (m is! AndroidWebViewCookieManager) return '';
  final l = await m.getCookies(url);
  return [for (final c in l) '${c.name}=${c.value}'].join('; ');
}

/// Asks for [url] as the browser would. Each step of a redirect gets only
/// the cookies of its own address.
Future<WebAnswer> fetchAsBrowser(
  String url, {
  String agent = '',
  String referer = '',
  Future<String> Function(Uri url)? cookies,
  int most = 80 << 20,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  if (agent.isNotEmpty) client.userAgent = agent;
  try {
    var at = Uri.parse(url);
    for (var hop = 0; hop < 6; hop++) {
      if (at.scheme != 'https' && at.scheme != 'http') break;
      final req = await client.getUrl(at).timeout(const Duration(seconds: 25));
      req.followRedirects = false;
      final ref = refererFor(referer, at);
      if (ref.isNotEmpty) req.headers.set('Referer', ref);
      req.headers.set('Accept', 'image/avif,image/webp,image/*,*/*;q=0.8');
      req.headers.set('Accept-Language', 'ru,en;q=0.8');
      final jar = await cookies?.call(at) ?? '';
      if (jar.isNotEmpty) req.headers.set('Cookie', jar);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final to = res.headers.value('location');
      if (res.isRedirect && to != null) {
        await res.drain<void>();
        at = at.resolve(to);
        continue;
      }
      final b = BytesBuilder(copy: false);
      await for (final c in res.timeout(const Duration(seconds: 30))) {
        b.add(c);
        if (b.length > most) throw const HttpException('слишком большой файл');
      }
      if (res.statusCode == 200 &&
          res.contentLength > 0 &&
          res.compressionState !=
              HttpClientResponseCompressionState.decompressed &&
          b.length != res.contentLength) {
        throw const HttpException('пришло не всё');
      }
      return WebAnswer(
        res.statusCode,
        b.takeBytes(),
        wait: int.tryParse(res.headers.value('retry-after') ?? '') ?? 0,
      );
    }
    throw const HttpException('страница водит по кругу');
  } finally {
    client.close(force: true);
  }
}

/// [url] into [target] as the browser would take it. What came of it before
/// («.part») is gone on from when the site allows and the file is the same.
/// A page instead of a file is given back as text and nothing is written.
Future<WebSaved> saveAsBrowser(
  String url,
  File target, {
  String agent = '',
  String referer = '',
  Future<String> Function(Uri url)? cookies,
  void Function(int got, int total)? onProgress,
  bool Function()? stopped,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  if (agent.isNotEmpty) client.userAgent = agent;
  final part = File('${target.path}.part'), mark = File('${target.path}.mark');
  bool stop() => stopped?.call() ?? false;
  try {
    var at = Uri.parse(url);
    // Its name may be told at the first step of several.
    var name = '';
    for (var hop = 0; hop < 8; hop++) {
      if (at.scheme != 'https' && at.scheme != 'http') break;
      if (stop()) return const WebSaved(0);
      final tag = await mark.exists() ? await mark.readAsString() : '';
      final have = tag.isNotEmpty && await part.exists()
          ? await part.length()
          : 0;
      final req = await client.getUrl(at).timeout(const Duration(seconds: 25));
      req.followRedirects = false;
      final ref = refererFor(referer, at);
      if (ref.isNotEmpty) req.headers.set('Referer', ref);
      req.headers
        ..set('Accept', 'text/html,application/xhtml+xml,*/*;q=0.8')
        ..set('Accept-Language', 'ru,en;q=0.8');
      if (have > 0) {
        req.headers
          ..set('Accept-Encoding', 'identity')
          ..set('Range', 'bytes=$have-')
          ..set('If-Range', tag);
      }
      final jar = await cookies?.call(at) ?? '';
      if (jar.isNotEmpty) req.headers.set('Cookie', jar);
      final res = await req.close().timeout(const Duration(seconds: 60));
      final said = nameInAnswer(res.headers.value('content-disposition'));
      if (said.isNotEmpty) name = said;
      final to = res.headers.value('location');
      if (res.isRedirect && to != null) {
        await res.drain<void>();
        at = at.resolve(to);
        continue;
      }
      if (res.statusCode == 416 && have > 0) {
        // The rest does not fit what is here: from the beginning.
        await res.drain<void>();
        await part.delete();
        await mark.delete();
        continue;
      }
      if (res.statusCode != 200 && res.statusCode != 206) {
        // Not listened to the end: a page of excuses may be long.
        return WebSaved(
          res.statusCode,
          wait: int.tryParse(res.headers.value('retry-after') ?? '') ?? 0,
          url: '$at',
        );
      }
      final type = res.headers.contentType?.mimeType ?? '';
      final chunks = StreamIterator(res.timeout(const Duration(seconds: 40)));
      try {
        final head = BytesBuilder();
        while (head.length < 16 && await chunks.moveNext()) {
          head.add(chunks.current);
        }
        final first = head.takeBytes();
        final on = res.statusCode == 206 && have > 0;
        if (!on &&
            (type == 'text/html' && said.isEmpty || looksLikePage(first))) {
          final b = BytesBuilder(copy: false)..add(first);
          while (b.length < 4 << 20 && await chunks.moveNext()) {
            b.add(chunks.current);
          }
          return WebSaved(
            200,
            url: '$at',
            page: utf8.decode(b.takeBytes(), allowMalformed: true),
          );
        }
        final plain =
            res.compressionState !=
            HttpClientResponseCompressionState.decompressed;
        final total = plain && res.contentLength > 0
            ? res.contentLength + (on ? have : 0)
            : -1;
        // A weak tag is not enough to join two halves by.
        final now =
            res.headers.value('etag') ??
            res.headers.value('last-modified') ??
            '';
        if (!on) {
          plain && now.isNotEmpty && !now.startsWith('W/')
              ? await mark.writeAsString(now, flush: true)
              : await mark.exists()
              ? await mark.delete()
              : null;
        }
        var got = on ? have : 0;
        final out = await part.open(
          mode: on ? FileMode.append : FileMode.write,
        );
        try {
          Future<void> put(List<int> c) async {
            await out.writeFrom(c);
            got += c.length;
            onProgress?.call(got, total);
          }

          await put(first);
          while (await chunks.moveNext()) {
            if (stop()) return const WebSaved(0);
            await put(chunks.current);
          }
        } finally {
          await out.close();
        }
        if (total > 0 && got != total) {
          throw const HttpException('пришло не всё');
        }
        if (await mark.exists()) await mark.delete();
        await part.rename(target.path);
        return WebSaved(200, name: name, url: '$at');
      } finally {
        await chunks.cancel();
      }
    }
    throw const HttpException('страница водит по кругу');
  } finally {
    client.close(force: true);
  }
}

/// How big the file at [url] is, 0 = the site does not say.
Future<int> sizeAsBrowser(
  String url, {
  String agent = '',
  String referer = '',
  Future<String> Function(Uri url)? cookies,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  if (agent.isNotEmpty) client.userAgent = agent;
  try {
    var at = Uri.parse(url);
    for (var hop = 0; hop < 5; hop++) {
      if (at.scheme != 'https' && at.scheme != 'http') return 0;
      final req = await client.headUrl(at).timeout(const Duration(seconds: 12));
      req.followRedirects = false;
      final ref = refererFor(referer, at);
      if (ref.isNotEmpty) req.headers.set('Referer', ref);
      final jar = await cookies?.call(at) ?? '';
      if (jar.isNotEmpty) req.headers.set('Cookie', jar);
      final res = await req.close().timeout(const Duration(seconds: 12));
      await res.drain<void>();
      final to = res.headers.value('location');
      if (res.isRedirect && to != null) {
        at = at.resolve(to);
        continue;
      }
      if (res.statusCode != 200 ||
          res.headers.contentType?.mimeType == 'text/html') {
        return 0;
      }
      return res.contentLength < 0 ? 0 : res.contentLength;
    }
  } catch (_) {
    // Not every site answers this.
  } finally {
    client.close(force: true);
  }
  return 0;
}
