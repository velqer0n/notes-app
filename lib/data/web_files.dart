/// Files a web page offers (archives of comics, PDFs, books): which they are,
/// how to call them, which of them are here already.
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:path/path.dart' as p;

import 'comic_name.dart';
import 'manga.dart';
import 'phone_folder.dart' show titleFor;
import 'vault.dart';
import 'web_photos.dart' show isWebAddress;

enum WebFileKind { archive, pdf, book, video, audio, other }

const _kinds = {
  'zip': WebFileKind.archive,
  'cbz': WebFileKind.archive,
  'rar': WebFileKind.archive,
  'cbr': WebFileKind.archive,
  '7z': WebFileKind.archive,
  'cb7': WebFileKind.archive,
  'tar': WebFileKind.archive,
  'cbt': WebFileKind.archive,
  'pdf': WebFileKind.pdf,
  'epub': WebFileKind.book,
  'fb2': WebFileKind.book,
  'djvu': WebFileKind.book,
  'mobi': WebFileKind.book,
  'azw3': WebFileKind.book,
  'doc': WebFileKind.book,
  'docx': WebFileKind.book,
  'rtf': WebFileKind.book,
  'txt': WebFileKind.book,
  'mp4': WebFileKind.video,
  'mkv': WebFileKind.video,
  'webm': WebFileKind.video,
  'avi': WebFileKind.video,
  'mov': WebFileKind.video,
  'mp3': WebFileKind.audio,
  'flac': WebFileKind.audio,
  'm4a': WebFileKind.audio,
  'ogg': WebFileKind.audio,
  'opus': WebFileKind.audio,
  'wav': WebFileKind.audio,
};

const webFileWords = {
  WebFileKind.archive: 'Архивы',
  WebFileKind.pdf: 'PDF',
  WebFileKind.book: 'Книги',
  WebFileKind.video: 'Видео',
  WebFileKind.audio: 'Звук',
  WebFileKind.other: 'Вид неизвестен',
};

/// «zip» of «…/Kano 1.zip?x=1», '' = no file of a known kind.
String fileEnding(String name) {
  final e = RegExp(
    r'\.([a-z\d]{2,5})$',
    caseSensitive: false,
  ).firstMatch(name.trim())?[1]?.toLowerCase();
  return e != null && _kinds.containsKey(e) ? e : '';
}

/// One file of a page, or a page where files may be.
class WebFile {
  final String url;

  /// What the page calls it: the link's words, its row, the picture's name.
  final String label;

  /// Its name as the address or the page gives it, with the ending; '' = the
  /// site will tell.
  final String name;

  /// As written beside it, 0 = not known.
  final int size;

  /// No file but a page to look for them on.
  final bool page;

  /// No address but a button to be touched on the page, by its number.
  final int press;
  const WebFile({
    required this.url,
    this.label = '',
    this.name = '',
    this.size = 0,
    this.page = false,
    this.press = 0,
  });

  String get key => press > 0 ? 'press:$press' : webFileKey(url);
  String get ext => fileEnding(name);
  WebFileKind get kind => _kinds[ext] ?? WebFileKind.other;

  /// As it will lie here.
  String get shown => niceFileName(name, label, url);

  static WebFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = '${j['u'] ?? ''}';
    if (!isWebAddress(url)) return null;
    final said = '${j['n'] ?? ''}'.trim();
    return WebFile(
      url: url,
      label: '${j['x'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
      name: fileEnding(said).isNotEmpty ? said : nameInAddress(url),
      size: sizeIn('${j['s'] ?? ''}'),
      page: j['y'] == 'l',
      press: (j['b'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The same file at another visit: without what only signs the address.
String webFileKey(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return url;
  final keep = [
    for (final q in u.query.split('&'))
      if (q.isNotEmpty &&
          !RegExp(
            r'^(token|sig|sign|signature|expires?|hash|key|t|ts|e|st|x-amz-.*)=',
            caseSensitive: false,
          ).hasMatch(q))
        q,
  ];
  return '${url.split('#').first.split('?').first}'
      '${keep.isEmpty ? '' : '?${keep.join('&')}'}';
}

String _decoded(String s) {
  try {
    return Uri.decodeComponent(s);
  } catch (_) {
    return s;
  }
}

/// «…/Kano%201.zip?x» and «…/get.php?file=Kano 1.zip» → «Kano 1.zip».
String nameInAddress(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return '';
  final last = _decoded(url.split(RegExp('[?#]')).first.split('/').last);
  if (fileEnding(last).isNotEmpty) return last;
  for (final q in u.query.split('&')) {
    final v = _decoded(q.split('=').skip(1).join('=').replaceAll('+', ' '));
    final name = v.split('/').last;
    if (fileEnding(name).isNotEmpty) return name;
  }
  return '';
}

/// «12,5 МБ» → bytes, 0 = no size in it.
int sizeIn(String s) {
  final m = RegExp(
    r'(\d+(?:[.,]\d+)?)\s*(гб|gi?b|мб|mi?b|кб|ki?b)(?![a-zа-я])',
    caseSensitive: false,
  ).firstMatch(s);
  if (m == null) return 0;
  final n = double.parse(m[1]!.replaceAll(',', '.'));
  return (n *
          switch (m[2]!.toLowerCase()[0]) {
            'г' || 'g' => 1 << 30,
            'м' || 'm' => 1 << 20,
            _ => 1 << 10,
          })
      .round();
}

final _loads = RegExp(
  r'^\W*(скачать|загрузить|download|dl|get|save|сохранить|открыть|open|read|'
  r'читать|direct|link|ссылка|файл|file|здесь|тут|here|torrent|'
  r'zip|cbz|cbr|rar|7z|pdf|epub|fb2)',
  caseSensitive: false,
);

/// Words that name the button and not what it gives.
bool saysNothing(String label) {
  var s = label
      .replaceAll(
        RegExp(
          r'\d+(?:[.,]\d+)?\s*(гб|gi?b|мб|mi?b|кб|ki?b)',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(RegExp(r'[()\[\]|·•—–:↓⬇📥]+'), ' ')
      .trim();
  while (true) {
    final m = _loads.firstMatch(s);
    if (m == null || m.end == 0) break;
    final rest = s.substring(m.end);
    // «Открытие» begins with «открыт» but is a word of its own.
    if (rest.isNotEmpty &&
        RegExp(r'^[a-zа-яё\d]').hasMatch(rest.toLowerCase())) {
      return false;
    }
    s = rest.trim();
  }
  return s.length < 2 && !RegExp(r'\d').hasMatch(s);
}

/// «83f2…c1.zip», «download.zip», «12345.zip»: names of the site's own.
bool _blank(String stem) {
  final s = stem.trim().toLowerCase();
  return s.length < 2 ||
      RegExp(r'^[\da-f-]{16,}$').hasMatch(s) ||
      RegExp(r'^\d{4,}$').hasMatch(s) ||
      RegExp(
        r'^(download|file|get|archive|index|view|attachment|files?)'
        r'[\s_-]*\d*$',
      ).hasMatch(s);
}

/// What can be a file's name on the phone.
String safeFileName(String s) {
  var n = s
      .replaceAll(RegExp(r'[\x00-\x1f\u200b-\u200f\u202a-\u202e]'), '')
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceFirst(RegExp(r'^[\s.]+'), '')
      .trim()
      .replaceFirst(RegExp(r'\s+(?=\.[A-Za-z\d]{2,5}$)'), '');
  final e = p.extension(n);
  final stem = p.basenameWithoutExtension(n);
  // Letters of two and three bytes: a name holds 255 bytes.
  if (stem.length > 80) n = '${stem.substring(0, 80).trim()}$e';
  return n;
}

/// The name of the file, or the words of the page where the site's own name
/// says nothing: chapters are told by it.
String niceFileName(String name, String label, String url) {
  final ext = fileEnding(name);
  final stem = ext.isEmpty
      ? name
      : name.substring(0, name.length - ext.length - 1);
  final clean = _decoded(stem).replaceAll('+', ' ');
  var says = saysNothing(label) ? '' : label;
  if (fileEnding(says).isNotEmpty) says = p.basenameWithoutExtension(says);
  final best = !_blank(clean)
      ? clean
      : says.isNotEmpty
      ? says
      : clean.isNotEmpty
      ? clean
      : 'Файл';
  return safeFileName(ext.isEmpty ? best : '$best.$ext');
}

/// The name a site gives in its answer.
String nameInAnswer(String? said) {
  if (said == null) return '';
  final wide = RegExp(
    r"filename\*\s*=\s*([\w-]*)'[^']*'([^;]+)",
    caseSensitive: false,
  ).firstMatch(said);
  if (wide != null) return _decoded(wide[2]!.trim().replaceAll('"', ''));
  final m = RegExp(
    r'filename\s*=\s*(?:"([^"]*)"|([^;]+))',
    caseSensitive: false,
  ).firstMatch(said);
  var n = (m?[1] ?? m?[2] ?? '').trim();
  // Written in UTF-8 as it is, and read a byte a letter.
  try {
    n = utf8.decode(latin1.encode(n));
  } catch (_) {}
  return _decoded(n).split(RegExp(r'[/\\]')).last;
}

/// The kind by the first bytes, where neither the name nor the site told.
String endingOf(List<int> head) {
  bool at(List<int> x) {
    if (head.length < x.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (head[i] != x[i]) return false;
    }
    return true;
  }

  if (at([0x50, 0x4b, 3, 4]) || at([0x50, 0x4b, 5, 6])) return 'zip';
  if (at([0x25, 0x50, 0x44, 0x46])) return 'pdf';
  if (at([0x52, 0x61, 0x72, 0x21])) return 'rar';
  if (at([0x37, 0x7a, 0xbc, 0xaf])) return '7z';
  return '';
}

/// A page came where a file was asked for.
bool looksLikePage(List<int> head) {
  final s = String.fromCharCodes(head.take(200)).trimLeft().toLowerCase();
  return s.startsWith('<!doctype html') ||
      s.startsWith('<html') ||
      s.startsWith('<head');
}

/// The ones to take of several forms of one thing: an archive of pages is
/// nearer to a comic than a PDF.
const _better = [
  'cbz',
  'zip',
  'cbr',
  'rar',
  'cb7',
  '7z',
  'cbt',
  'tar',
  'epub',
  'pdf',
];

/// Keys of those that are the same thing in another form.
Set<String> otherForms(Iterable<WebFile> l) {
  final by = <String, List<WebFile>>{};
  for (final f in l) {
    if (f.ext.isEmpty || !_better.contains(f.ext)) continue;
    (by[p.basenameWithoutExtension(f.shown).toLowerCase()] ??= []).add(f);
  }
  final out = <String>{};
  for (final g in by.values) {
    final exts = {for (final f in g) f.ext};
    if (exts.length < 2) continue;
    final best = _better.firstWhere(exts.contains);
    out.addAll([
      for (final f in g)
        if (f.ext != best) f.key,
    ]);
  }
  return out;
}

/// Files the page [text] at [base] offers; pages of one file each are looked
/// into this way without being shown.
List<WebFile> filesOnPage(String text, String base) {
  final d = html.parse(text);
  final at = Uri.parse(base);
  final sure = <String, WebFile>{}, maybe = <String, WebFile>{};
  final title =
      d.querySelector('h1')?.text.trim() ??
      d.querySelector('title')?.text.trim() ??
      '';
  bool outside(dom.Element e) {
    for (dom.Element? x = e; x != null; x = x.parent) {
      if (const {'header', 'nav', 'footer'}.contains(x.localName)) return true;
    }
    return false;
  }

  for (final a in d.querySelectorAll('a[href]')) {
    final Uri u;
    try {
      u = at.resolve(a.attributes['href']!.trim());
    } catch (_) {
      continue;
    }
    final url = '$u';
    if (!isWebAddress(url) || outside(a)) continue;
    final words = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final said = a.attributes['download'] ?? '';
    final name = [
      said,
      nameInAddress(url),
      words,
    ].firstWhere((s) => fileEnding(s).isNotEmpty, orElse: () => '');
    final f = WebFile(
      url: url,
      name: name,
      label: saysNothing(words) ? title : words,
      size: sizeIn(words),
    );
    if (name.isNotEmpty) {
      sure.putIfAbsent(f.key, () => f);
    } else if ((a.attributes.containsKey('download') ||
            RegExp(
              r'^\W*(скачать|загрузить|download)',
              caseSensitive: false,
            ).hasMatch(words)) &&
        !RegExp(
          r'прилож|\bapps?\b|android|ios',
          caseSensitive: false,
        ).hasMatch(words) &&
        url.split('#').first != base.split('#').first) {
      maybe.putIfAbsent(f.key, () => f);
    }
  }
  if (sure.isEmpty) return maybe.values.toList();
  final less = otherForms(sure.values);
  return [
    for (final f in sure.values)
      if (!less.contains(f.key)) f,
  ];
}

/// Addresses of one kind have one shape: «/read/12/3.html», «/read/12/4.html».
String pageShape(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return '';
  final parts = [
    for (final s in u.pathSegments)
      if (s.isNotEmpty) s,
  ];
  if (parts.isEmpty) return '${u.host}/0/';
  return '${u.host}/${parts.length - 1}/'
      '${parts.take(parts.length - 1).map((s) => s.replaceAll(RegExp(r'\d+'), '#')).join('/')}'
      '${RegExp(r'\d').hasMatch(parts.last) ? '/#' : ''}';
}

/// Of many links of a page those that lead to pages of one kind: «/book/1»,
/// «/book/2»… The rest are tags, authors, comments.
Set<String> alikePages(Iterable<WebFile> l) {
  final by = <String, Set<String>>{};
  for (final f in l) {
    final shape = pageShape(f.url);
    (by[shape] ??= {}).add(f.key);
  }
  if (by.isEmpty) return const {};
  return by.values.reduce((a, b) => b.length > a.length ? b : a);
}

/// The comic this name speaks of when its chapter is here already, by what
/// the archive calls it; folders that are locked are never told of.
String? alreadyHere(Vault v, String file, {String comic = ''}) {
  final stem = p.basenameWithoutExtension(file);
  if (isGalleryName(stem) || comicName(stem).tells) {
    final c = comicName(stem);
    final n = titleFor(v, c.title, by: c.data);
    return n != null && chaptersOf(n).isNotEmpty ? n.displayTitle : null;
  }
  final c = parseChapterName(stem);
  if (c == null) {
    final n = titleFor(v, stem);
    return n != null && chaptersOf(n).isNotEmpty ? n.displayTitle : null;
  }
  final n = titleFor(v, c.title.isEmpty ? comic : c.title);
  if (n == null) return null;
  return chaptersOf(n).any(
        (x) =>
            x.number == c.number &&
            x.number.isNotEmpty &&
            (x.volume == c.volume || x.volume.isEmpty || c.volume.isEmpty),
      )
      ? n.displayTitle
      : null;
}

/// Why a file did not come, in words.
String whyNoFile(int status) => switch (status) {
  0 => 'нет связи с сайтом',
  200 => 'на странице не нашлось файла',
  401 || 403 => 'сайт не отдаёт без входа или нажатия',
  404 || 410 => 'на сайте этого больше нет',
  429 => 'сайт просит подождать',
  >= 500 => 'сайт сам сломался',
  _ => 'ответ $status',
};
