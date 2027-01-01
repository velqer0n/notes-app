/// Where a site opened in the app may lead by itself and where it is asked
/// first: an advert that opens itself over the page left no way back.
library;

import 'web_files.dart' show nameInAddress;

/// «www.a.site.ru» → «site.ru»: what belongs to one owner.
String siteOf(String host) {
  final l = host.toLowerCase().split('.');
  if (l.length < 3 || RegExp(r'^[\d.]+$').hasMatch(host)) return l.join('.');
  // «co.uk», «com.br»: the name stands before both.
  final two = l[l.length - 2].length <= 3 && l.last.length == 2;
  return l.sublist(l.length - (two ? 3 : 2)).join('.');
}

/// Signing in goes through these from any site, and there is no advert.
const _signIn = {
  'vk.com',
  'vk.ru',
  'ok.ru',
  'mail.ru',
  'yandex.ru',
  'yandex.com',
  'google.com',
  'apple.com',
  'microsoftonline.com',
  'live.com',
  'facebook.com',
  'twitter.com',
  'x.com',
  'discord.com',
  'github.com',
  'telegram.org',
  'cloudflare.com',
  'hcaptcha.com',
};

/// Whether the page at [from] may open [to] without a question. [link]: the
/// address of the link that was touched just now; [been]: sites the user was
/// at; [settled]: the page has come whole (before that it is still on its way
/// to where it was asked to go).
bool mayLead(
  String from,
  String to, {
  String link = '',
  Set<String> been = const {},
  bool settled = true,
}) {
  final t = siteOf(Uri.tryParse(to)?.host ?? '');
  if (t.isEmpty || !settled) return true;
  final f = siteOf(Uri.tryParse(from)?.host ?? '');
  return f.isEmpty ||
      f == t ||
      been.contains(t) ||
      _signIn.contains(t) ||
      link.isNotEmpty && siteOf(Uri.tryParse(link)?.host ?? '') == t;
}

/// What a site would like to open, asked about.
class WebWish {
  final String url;

  /// Another app of the phone («vk://…») and not a page.
  final bool app;

  /// A file to be taken, no page.
  final bool file;

  /// The page to open instead when there is no such app.
  final String instead;
  const WebWish(
    this.url, {
    this.app = false,
    this.file = false,
    this.instead = '',
  });

  /// The page makes the file itself, there is no address to ask for.
  bool get inside => url.startsWith(RegExp('(blob|data):'));

  String get words => inside
      ? 'Этот файл сайт собирает прямо на странице, сюда он не скачается. '
            'Попробуйте в браузере телефона'
      : file
      ? 'Сайт отдаёт файл${nameInAddress(url).isEmpty ? '' : ': ${nameInAddress(url)}'}'
      : app
      ? 'Сайт хочет открыть приложение на телефоне${_app.isEmpty ? '' : ' ($_app)'}'
      : 'Сайт сам открывает другой: ${Uri.tryParse(url)?.host ?? url}';

  String get _app {
    final pack = RegExp(r';package=([\w.]+)').firstMatch(url)?[1];
    return pack ?? Uri.tryParse(url)?.scheme ?? '';
  }

  /// Null = a page like any other.
  static WebWish? appIn(String url) {
    final scheme = RegExp(r'^([a-z][\w+.-]*):').firstMatch(url)?[1];
    if (scheme == null ||
        const {
          'http',
          'https',
          'about',
          'data',
          'blob',
          'javascript',
          'file',
        }.contains(scheme)) {
      return null;
    }
    final back = RegExp(r';S\.browser_fallback_url=([^;]+)').firstMatch(url);
    final page = back == null ? '' : Uri.decodeComponent(back[1]!);
    return WebWish(
      url,
      app: true,
      instead: page.startsWith(RegExp('https?://')) ? page : '',
    );
  }
}

/// The page to name when a file of a site is asked for, as browsers do: whole
/// to the site itself, only its beginning to others.
String refererFor(String page, Uri file) {
  final p = Uri.tryParse(page);
  if (p == null || !p.hasAuthority) return '';
  if (p.isScheme('https') && !file.isScheme('https')) return '';
  return p.origin == file.origin ? '${p.removeFragment()}' : '${p.origin}/';
}

/// Why a picture did not come, in words; [status] 0 = no answer at all.
String whyNot(int status) => switch (status) {
  0 => 'нет связи с сайтом',
  200 => 'вместо фото пришло что-то другое',
  401 || 403 => 'сайт не отдаёт',
  404 || 410 => 'на сайте этого больше нет',
  429 => 'сайт просит подождать',
  >= 500 => 'сайт сам сломался',
  _ => 'ответ $status',
};
