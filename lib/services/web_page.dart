/// A site opened inside the app, in Android's own browser window: the user
/// signs in there as in any browser, the app never sees the password.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'net_gate.dart';

abstract class WebPage {
  /// Where it is now, and how much of it has come (100 = all).
  final address = ValueNotifier<String>('');
  final loaded = ValueNotifier<int>(100);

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

  void dispose() {
    address.dispose();
    loaded.dispose();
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

class AndroidWebPage extends WebPage {
  final _c = WebViewController();
  var _gone = false;

  AndroidWebPage() {
    NetGate.instance.addListener(_gate);
    unawaited(_c.setJavaScriptMode(JavaScriptMode.unrestricted));
    unawaited(
      _c.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (n) => _gone ? null : loaded.value = n,
          onUrlChange: (u) => _gone ? null : address.value = u.url ?? '',
          onPageFinished: (u) {
            if (_gone) return;
            address.value = u;
            loaded.value = 100;
          },
          // A site may only open pages: no other apps («vk://…»), no files.
          onNavigationRequest: (r) =>
              RegExp('^(https?|about|data|blob):').hasMatch(r.url) &&
                  _may(r.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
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
    if (NetGate.instance.closed && !_gone) {
      unawaited(_c.loadRequest(Uri.parse('about:blank')));
    }
  }

  @override
  Widget view() => WebViewWidget(controller: _c);
  @override
  Future<void> open(String url) async {
    if (_may(url)) await _c.loadRequest(Uri.parse(url));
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
    _gone = true;
    NetGate.instance.removeListener(_gate);
    // Nothing goes on playing or loading behind.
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
      if (referer.isNotEmpty) req.headers.set('Referer', referer);
      req.headers.set('Accept', 'image/avif,image/webp,image/*,*/*;q=0.8');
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
