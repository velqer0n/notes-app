/// A folder of the phone taken into the vault: what lies there is looked
/// through, sorted into titles with chapters, pictures and other files, and
/// copied (encrypted) under the same folders.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import '../core/image_size.dart';
import '../core/natural_sort.dart';
import 'day_log.dart' show isSecret;
import 'author_of.dart';
import 'common_data.dart' show fillFromFolders;
import 'comic_info.dart';
import 'comic_name.dart';
import 'episodes.dart';
import 'title_parts.dart';
import 'file_date.dart';
import 'manga.dart';
import 'models.dart';
import 'odd_pictures.dart' show isOddPicture;
import 'page_zip.dart';
import 'variants.dart';
import 'vault.dart';

const _archives = {'.zip', '.cbz'};

/// Archives that cannot be looked into here.
const _foreign = {'.rar', '.cbr', '.7z', '.cb7'};

/// Looks into archives that are not zip, by the phone.
class Unboxer {
  final Future<List<ZipEntry>> Function(File f) names;
  final Future<void> Function(File f, File zip) toZip;
  const Unboxer(this.names, this.toZip);
}

const _videos = {
  '.mp4',
  '.mkv',
  '.webm',
  '.mov',
  '.avi',
  '.3gp',
  '.m4v',
  '.ts',
  '.mpg',
  '.mpeg',
  '.wmv',
  '.flv',
};
const _sounds = {
  '.mp3',
  '.m4a',
  '.ogg',
  '.opus',
  '.flac',
  '.wav',
  '.aac',
  '.wma',
  '.amr',
  '.oga',
};
const _papers = {
  '.pdf',
  '.epub',
  '.fb2',
  '.txt',
  '.doc',
  '.docx',
  '.rtf',
  '.djvu',
  '.mobi',
  '.azw3',
  '.md',
  '.html',
  '.xls',
  '.xlsx',
  '.ppt',
  '.pptx',
  '.pps',
  '.ppsx',
  '.odt',
  '.ods',
  '.odp',
  '.azw',
  '.prc',
};
const _pictures = {'.heic', '.heif'};

AttachmentKind kindOfName(String name) {
  final e = p.extension(name).toLowerCase();
  if (isPageName(name) || _pictures.contains(e) || isOddPicture(name)) {
    return AttachmentKind.image;
  }
  if (_videos.contains(e)) return AttachmentKind.video;
  if (_sounds.contains(e)) return AttachmentKind.audio;
  return AttachmentKind.file;
}

class FoundFile {
  /// From the folder chosen, with «/».
  final String path;
  final File file;
  final int size;
  final int time;

  /// The same archive as a zip, made for as long as it is read.
  File? zip;
  FoundFile(this.path, this.file, this.size, this.time);

  File get readable => zip ?? file;

  String get name => p.posix.basename(path);
  String get stamp => '$size:$time';
}

/// One line to tick: a chapter (an archive, a folder of pages, a folder
/// inside an archive) or a file.
class FoundItem {
  final List<FoundFile> files;
  final ChapterName? chapter;

  /// The folder of the pages inside an archive that holds several chapters.
  final String? dir;
  final int pages;

  /// What a file by its pages says of it.
  final ComicInfo? info;

  /// A comic by itself: who made it and in what language, of this very file.
  final Map<String, dynamic>? own;
  bool on = true;
  FoundItem(
    this.files, {
    this.chapter,
    this.dir,
    this.pages = 0,
    this.info,
    this.own,
  });

  /// Fewer pages than there must be: how many are missing.
  int get missing =>
      info == null || !info!.whole || pages == 0 || pages >= info!.pages
      ? 0
      : info!.pages - pages;

  int get bytes => files.fold(0, (a, f) => a + f.size);
  bool get isArchive =>
      files.length == 1 &&
      (isForeign ||
          _archives.contains(p.extension(files.single.name).toLowerCase()));

  /// Chapters in a rar or 7z: made a zip on the way in.
  bool get isForeign =>
      chapter != null &&
      files.length == 1 &&
      _foreign.contains(p.extension(files.single.name).toLowerCase());

  /// A comic in a PDF: its pages are drawn as pictures on the way in.
  bool get isPdf => chapter != null && files.length == 1 && _pdf(files.single);
}

bool _pdf(FoundFile f) => f.name.toLowerCase().endsWith('.pdf');

/// What a PDF looks like: pages of pictures with hardly a word are a comic.
typedef PdfLook = ({bool comic, bool strip, int pages});

/// Draws the pages of [pdf] into [zip]; [go] hears the share, false stops.
typedef PdfToZip = Future<void> Function(
  File pdf,
  File zip,
  bool Function(double) go,
);

enum FoundKind { chapters, pictures, files, other }

class FoundGroup {
  /// Its folder, from the one chosen; '' is that one.
  final String folder;
  FoundKind kind;
  String title;
  final List<FoundItem> items;

  /// Pictures lying by the chapters.
  final List<FoundFile> covers;
  bool strip;
  bool on;

  /// The very title it goes to, whatever its name.
  Node? to;

  /// Who made it and in what language, for the title's fields.
  Map<String, dynamic> about = {};
  FoundGroup(
    this.folder,
    this.kind,
    this.title,
    this.items, {
    List<FoundFile>? covers,
    this.strip = false,
    this.on = true,
  }) : covers = covers ?? [];

  Iterable<FoundItem> get chosen => on ? items.where((i) => i.on) : const [];
  int get bytes => items.fold(0, (a, i) => a + i.bytes);

  /// Folders with numbers for names may be chapters or not: the user says.
  bool get fromFolders =>
      kind == FoundKind.chapters &&
      items.isNotEmpty &&
      items.every((i) => !i.isArchive && !i.isPdf);
  bool get fromPdf =>
      kind == FoundKind.chapters &&
      items.isNotEmpty &&
      items.every((i) => i.isPdf);
  bool get hasPdf =>
      kind == FoundKind.files && items.any((i) => _pdf(i.files.single));

  /// Papers, not a comic.
  void asFiles() {
    final files = [for (final i in items) ...i.files];
    items
      ..clear()
      ..addAll([
        for (final f in files) FoundItem([f]),
      ]);
    kind = FoundKind.files;
    strip = false;
  }

  /// The ticked ones as a group of their own, called [name].
  FoundGroup split(String name) {
    final out = items.where((i) => i.on).toList();
    items.removeWhere((i) => i.on);
    parts = const [];
    return FoundGroup(folder, kind, name, out, strip: strip)
      ..about = {...about};
  }

  /// What this was put together of ([joinLanguage]), to be taken apart.
  List<FoundGroup> parts = const [];

  FoundGroup _copy() => FoundGroup(
    folder,
    kind,
    title,
    [...items],
    covers: [...covers],
    strip: strip,
    on: on,
  )..about = {...about};

  /// The same comic in another language: each becomes a chapter called by its
  /// language.
  void joinLanguage(FoundGroup o) {
    parts = [
      ...parts.isEmpty ? [_copy()] : parts,
      ...o.parts.isEmpty ? [o._copy()] : o.parts,
    ];
    List<String> of(FoundGroup g, String k) => [
      for (final x in (g.about[k] as List?) ?? const []) '$x',
    ];
    List<FoundItem> all(FoundGroup g) => [
      for (final i in g.items)
        FoundItem(
          i.files,
          chapter: i.chapter,
          dir: i.dir,
          pages: i.pages,
          info: i.info,
          own: i.own ?? g.about,
        )..on = i.on,
    ];
    final both = [...all(this), ...all(o)];
    about = {
      ...o.about,
      ...about,
      for (final k in const ['langs', 'translators', 'artists', 'tags'])
        if ({...of(this, k), ...of(o, k)}.toList() case final l
            when l.isNotEmpty)
          k: l,
    };
    final other = {
      ...of(this, 'aliases'),
      if (titleKey(o.title) != titleKey(title)) o.title,
      ...of(o, 'aliases'),
    }..remove(title);
    if (other.isNotEmpty) about['aliases'] = other.toList();
    items
      ..clear()
      ..addAll(both);
    covers.addAll(o.covers);
    nameByLanguage();
  }

  /// Several whole comics under one title: called by their languages, and by
  /// who translated where the language is the same.
  void nameByLanguage() {
    String of(FoundItem i, String k) =>
        ((i.own?[k] as List?) ?? const []).join(', ');
    String file(FoundItem i) =>
        p.basenameWithoutExtension(i.files.first.name).trim();
    final langs = [for (final i in items) of(i, 'langs')];
    final names = [
      for (final (n, i) in items.indexed)
        if (langs[n].isEmpty)
          file(i)
        else if (langs.where((l) => l == langs[n]).length == 1)
          langs[n]
        else
          '${langs[n]} · '
              '${of(i, 'translators').isEmpty ? file(i) : of(i, 'translators')}',
    ];
    final was = [...items];
    items.clear();
    for (final (n, i) in was.indexed) {
      var name = names[n];
      if (names.indexOf(name) < n) name = '$name ($n)';
      items.add(
        FoundItem(
          i.files,
          chapter: (title: title, volume: '', number: '', name: name),
          dir: i.dir,
          pages: i.pages,
          info: i.info,
          own: i.own,
        )..on = i.on,
      );
    }
  }

  /// All of [o] comes here.
  void join(FoundGroup o) {
    parts = const [];
    items.addAll(o.items);
    covers.addAll(o.covers);
    if (kind == FoundKind.chapters) {
      items.sort((a, b) => _byChapter(a.chapter!, b.chapter!));
    } else {
      items.sort(
        (a, b) => naturalCompare(a.files.single.path, b.files.single.path),
      );
    }
  }

  /// Its PDFs taken out as comics, a title each or together by their names.
  List<FoundGroup> takePdfs() {
    final pdfs = [
      for (final i in items)
        if (_pdf(i.files.single)) i.files.single,
    ];
    items.removeWhere((i) => _pdf(i.files.single));
    final names = [for (final f in pdfs) p.basenameWithoutExtension(f.name)];
    final chapters = nameChapters(names);
    final out = <String, FoundGroup>{};
    for (final (i, f) in pdfs.indexed) {
      final c =
          chapters[i] ?? (title: names[i], volume: '', number: '1', name: '');
      final t = c.title.isEmpty ? title : c.title;
      (out[titleKey(t)] ??= FoundGroup(
        folder,
        FoundKind.chapters,
        t,
        [],
      )).items.add(FoundItem([f], chapter: c));
    }
    for (final g in out.values) {
      g.items.sort((a, b) => _byChapter(a.chapter!, b.chapter!));
    }
    return out.values.toList();
  }

  void asPictures() {
    final files = [for (final i in items) ...i.files, ...covers];
    covers.clear();
    items
      ..clear()
      ..addAll([
        for (final f in files) FoundItem([f]),
      ]);
    kind = FoundKind.pictures;
    strip = false;
  }

  /// All its pictures are the pages of one chapter.
  void asChapter([ComicInfo? info]) {
    final files = [for (final i in items) ...i.files];
    final n = parseChapterName(title);
    items
      ..clear()
      ..add(
        FoundItem(
          files,
          chapter: n ?? (title: title, volume: '', number: '1', name: ''),
          pages: files.length,
          info: info,
        ),
      );
    if (n != null && n.title.isNotEmpty) title = n.title;
    kind = FoundKind.chapters;
  }
}

class FoundFolder {
  final String path;
  final List<FoundGroup> groups;

  /// Archives that cannot be read here.
  final int foreign;

  /// Files that were taken from here before.
  final int known;

  /// Looked at and not the same comic ([joinTranslations]).
  final Set<(FoundGroup, FoundGroup)> differ;
  const FoundFolder(
    this.path,
    this.groups,
    this.foreign,
    this.known, {
    this.differ = const {},
  });

  int get chosenBytes => [
    for (final g in groups)
      for (final i in g.chosen) i.bytes,
  ].fold(0, (a, b) => a + b);
}

/// The chapter each of [names] speaks of. A number in the middle or in words
/// is believed only when others there are of the same title.
List<ChapterName?> nameChapters(List<String> names) {
  final sure = [for (final s in names) parseChapterName(s)];
  final guess = [
    for (final (i, s) in names.indexed) sure[i] == null ? splitSeries(s) : null,
  ];
  final count = <String, int>{};
  for (final n in [...sure, ...guess].nonNulls) {
    final k = titleKey(n.title);
    count[k] = (count[k] ?? 0) + 1;
  }
  final out = <ChapterName?>[];
  final had = <String>{
    for (final n in sure.nonNulls)
      '${titleKey(n.title)}:${n.volume}:${n.number}',
  };
  for (final (i, s) in names.indexed) {
    var n = sure[i];
    if (n == null) {
      final g = guess[i];
      if (g != null && count[titleKey(g.title)]! > 1) {
        // Two of the same number would be taken for one chapter.
        n = had.add('${titleKey(g.title)}::${g.number}')
            ? g
            : (title: g.title, volume: '', number: '', name: s);
      }
    }
    out.add(n);
  }
  return out;
}

/// The nearest folder that holds all of [paths].
String commonFolder(Iterable<String> paths) {
  var at = p.dirname(paths.first);
  while (!paths.every((s) => p.isWithin(at, s))) {
    at = p.dirname(at);
  }
  return at;
}

/// Looks through [root] with everything under it. With [only] just these
/// files and folders of it; with [given] nothing is looked for: these files,
/// each with its path, are sorted. [look] tells comics among PDFs. [seen]:
/// what was taken before, by path. [report] hears how many files were found
/// so far; its false stops (null comes back).
Future<FoundFolder?> scanFolder(
  Directory root, {
  Map<String, String> seen = const {},
  Set<String>? only,
  List<(File, String)>? given,
  Future<PdfLook> Function(File pdf)? look,
  bool Function(int files)? report,
  Unboxer? boxes,
  Iterable<String> authors = const [],
}) async {
  final heap = _heaps.contains(p.basename(root.path).toLowerCase());
  final by = <String, List<FoundFile>>{};
  var known = 0, count = 0, foreign = 0;
  Future<bool> walk(Directory d, String rel, int depth, bool every) async {
    final subs = <Directory>[];
    try {
      await for (final e in d.list(followLinks: false)) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          // Other apps' own folders are closed even to a permitted app.
          if (rel.isEmpty && name == 'Android') continue;
          if (!every &&
              !only!.any((s) => s == e.path || p.isWithin(e.path, s))) {
            continue;
          }
          subs.add(e);
        } else if (e is File) {
          if (!every && !only!.contains(e.path)) continue;
          final s = await e.stat();
          if (s.size <= 0) continue;
          final path = rel.isEmpty ? name : '$rel/$name';
          final f = FoundFile(
            path,
            e,
            s.size,
            s.modified.millisecondsSinceEpoch ~/ 1000,
          );
          if (seen[path] == f.stamp) {
            known++;
            continue;
          }
          (by[rel] ??= []).add(f);
          if (++count % 50 == 0 && report?.call(count) == false) return false;
        }
      }
    } on FileSystemException {
      // A folder the phone does not open is passed by.
      return true;
    }
    if (depth >= 12) return true;
    for (final s in subs) {
      final name = p.basename(s.path);
      if (!await walk(
        s,
        rel.isEmpty ? name : '$rel/$name',
        depth + 1,
        every || only!.contains(s.path),
      )) {
        return false;
      }
    }
    return true;
  }

  if (given != null) {
    for (final (f, path) in given) {
      final s = await f.stat();
      if (s.size <= 0) continue;
      final d = p.posix.dirname(path);
      (by[d == '.' ? '' : d] ??= []).add(
        FoundFile(path, f, s.size, s.modified.millisecondsSinceEpoch ~/ 1000),
      );
      count++;
    }
  } else if (!await walk(root, '', 0, only == null)) {
    return null;
  }

  final groups = <FoundGroup>[];
  final strips = <String, bool>{};
  String nameOf(String rel) =>
      rel.isEmpty ? folderTitle(root.path) : p.posix.basename(rel);
  FoundGroup chapters(String rel, String title, [Map? about]) {
    final key = titleKey(title);
    return groups.firstWhere(
      (g) =>
          g.folder == rel &&
          g.kind == FoundKind.chapters &&
          titleKey(g.title) == key &&
          !(about != null && ofOthers(g.about, about)),
      orElse: () {
        final g = FoundGroup(rel, FoundKind.chapters, title, []);
        groups.add(g);
        return g;
      },
    );
  }

  // Folders full of pages, named by a number, beside others alike.
  final paged = <String, ChapterName>{};
  for (final MapEntry(:key, :value) in by.entries) {
    if (key.isEmpty ||
        !value.every((f) => isPageName(f.name) || isComicInfo(f.name))) {
      continue;
    }
    if (value.where((f) => isPageName(f.name)).length < 2) continue;
    final n = parseChapterName(p.posix.basename(key));
    if (n == null || _isYear(n)) continue;
    paged[key] = n;
  }
  String up(String rel) =>
      p.posix.dirname(rel) == '.' ? '' : p.posix.dirname(rel);
  final said = RegExp('глава|chapter|chap', caseSensitive: false);
  paged.removeWhere(
    (rel, _) =>
        !said.hasMatch(p.posix.basename(rel)) &&
        paged.keys.where((o) => up(o) == up(rel)).length < 2,
  );

  for (final rel in by.keys.toList()..sort(naturalCompare)) {
    final files = by[rel]!..sort((a, b) => naturalCompare(a.path, b.path));
    // «Кит.json» is of «Кит.cbz»; one by itself is of all there is here.
    final papers = [
      for (final f in files)
        if (isComicInfo(f.name)) f,
    ];
    final said = <String, ComicInfo>{};
    for (final f in papers.take(50)) {
      if (f.size > comicInfoMost) continue;
      try {
        final i = readComicInfo(
          f.name,
          await f.file.readAsBytes(),
          authors: authors,
        );
        if (i != null) said[p.basenameWithoutExtension(f.name)] = i;
      } catch (_) {
        // Not read: it is only a hint.
      }
    }
    final info = said.length == 1 ? said.values.single : null;
    if (paged[rel] case final n?) {
      final from = up(rel);
      final pages = [
        for (final f in files)
          if (!papers.contains(f)) f,
      ];
      chapters(from, n.title.isEmpty ? nameOf(from) : n.title).items.add(
        FoundItem(pages, chapter: n, pages: pages.length, info: info),
      );
      if (papers.isNotEmpty) {
        groups.add(
          FoundGroup(rel, FoundKind.other, nameOf(rel), [
            for (final f in papers) FoundItem([f]),
          ], on: false),
        );
      }
      continue;
    }
    final pictures = <FoundFile>[];
    final rest = <FoundFile>[];
    final other = <FoundFile>[];
    // Archives and PDFs without a number at the end, and what they are.
    final books = <FoundItem>[];
    for (final f in files) {
      final ext = p.extension(f.name).toLowerCase();
      if (_foreign.contains(ext)) {
        List<FoundItem> found = const [];
        try {
          if (boxes != null) {
            found = _chaptersIn(PageZip.listed(await boxes.names(f.file)), f);
          }
        } catch (_) {
          // Spoiled, or under a password.
        }
        if (found.isEmpty) {
          foreign++;
          other.add(f);
        }
        books.addAll(found);
        if (report?.call(count) == false) return null;
      } else if (_archives.contains(ext)) {
        final found = await _lookInto(f, authors);
        if (found.isEmpty) {
          other.add(f);
          continue;
        }
        books.addAll(found);
        if (report?.call(count) == false) return null;
      } else if (look != null && _pdf(f)) {
        final l = await look(f.file);
        if (l.comic) {
          strips[f.path] = l.strip;
          final base = p.basenameWithoutExtension(f.name);
          books.add(
            FoundItem(
              [f],
              chapter:
                  (isGalleryName(base) ? null : parseChapterName(base)) ??
                  (title: '', volume: '', number: '', name: base),
              pages: l.pages,
            ),
          );
        } else {
          rest.add(f);
        }
        if (report?.call(count) == false) return null;
      } else if (kindOfName(f.name) == AttachmentKind.image) {
        pictures.add(f);
      } else if (_videos.contains(ext) ||
          _sounds.contains(ext) ||
          _papers.contains(ext)) {
        rest.add(f);
      } else {
        other.add(f);
      }
    }
    final names = nameChapters([
      for (final b in books)
        if (b.dir == null &&
            !isGalleryName(p.basenameWithoutExtension(b.files.single.name)))
          p.basenameWithoutExtension(b.files.single.name)
        else
          '',
    ]);
    for (final (i, b) in books.indexed) {
      final n = b.chapter!;
      final info =
          b.info ??
          (b.dir != null
              ? null
              : said[p.basenameWithoutExtension(b.files.single.name)] ??
                    (books.length == 1 && said.length == 1
                        ? said.values.single
                        : null));
      // It says itself what it is, whatever the file is called.
      if (info != null && info.whole && b.dir == null) {
        final t = info.title.isEmpty ? nameOf(rel) : info.title;
        final own = fillAbout({
          ...info.data,
        }, comicName(n.name, authors: authors).data);
        final g = chapters(rel, t, own);
        fillAbout(g.about, own);
        g.items.add(
          FoundItem(
            b.files,
            chapter: (title: t, volume: '', number: '1', name: ''),
            pages: b.pages,
            info: info,
            own: own,
          ),
        );
        continue;
      }
      final better = b.dir == null && n.title.isEmpty && n.number.isEmpty
          ? names[i]
          : null;
      // A comic by itself is a title of its own: a PDF, one whose name tells
      // who made it, any that lies among the phone's downloads.
      final bare = better == null && b.dir == null && n.title.isEmpty;
      final whole = bare && n.number.isEmpty
          ? comicName(n.name, authors: authors)
          : null;
      final alone =
          whole != null && (b.isPdf || whole.tells || rel.isEmpty && heap);
      final c =
          better ??
          (alone ? (title: whole.title, volume: '', number: '1', name: '') : n);
      // What the file says of itself goes before the name of the folder.
      final told = b.info?.title ?? '';
      final title = c.title.isNotEmpty
          ? c.title
          : told.isNotEmpty
          ? told
          : nameOf(rel);
      final g = chapters(
        rel,
        title,
        alone
            ? whole.data
            : told.isNotEmpty
            ? b.info!.data
            : null,
      );
      if (alone) g.about = {...whole.data, ...g.about};
      if (info != null) fillAbout(g.about, info.data);
      g.items.add(
        FoundItem(
          b.files,
          chapter: c,
          dir: b.dir,
          pages: b.pages,
          info: info,
          own: alone
              ? fillAbout({...whole.data}, info?.data ?? const {})
              : null,
        ),
      );
    }
    final here = groups
        .where((g) => g.folder == rel && g.kind == FoundKind.chapters)
        .toList();
    pictures.removeWhere((f) {
      final name = titleKey(p.basenameWithoutExtension(f.name));
      for (final g in here) {
        final t = titleKey(g.title);
        if (t.length > 2 && name.startsWith(t) ||
            // A folder of its own for the title.
            rel.isNotEmpty && here.length == 1) {
          g.covers.add(f);
          return true;
        }
      }
      return false;
    });
    List<FoundItem> one(List<FoundFile> l) => [
      for (final f in l) FoundItem([f]),
    ];

    /// Those of one name go together, the others by the folder's name.
    void put(FoundKind kind, List<FoundFile> l, int least) {
      final series = seriesOf([
        for (final f in l) p.basenameWithoutExtension(f.name),
      ], least: least);
      final taken = <int>{};
      for (final MapEntry(:key, :value) in series.entries) {
        // The folder is of this one thing, and has its name.
        if (rel.isNotEmpty && value.length == l.length ||
            titleKey(key) == titleKey(nameOf(rel))) {
          continue;
        }
        taken.addAll(value);
        groups.add(
          FoundGroup(rel, kind, key, one([for (final i in value) l[i]])),
        );
      }
      final left = [
        for (final (i, f) in l.indexed)
          if (!taken.contains(i)) f,
      ];
      if (left.isNotEmpty) {
        groups.add(FoundGroup(rel, kind, nameOf(rel), one(left)));
      }
    }

    if (info != null && info.whole && books.isEmpty && pictures.length > 1) {
      // Pages lying as they are, with a file that tells of them.
      groups.add(
        FoundGroup(
            rel,
            FoundKind.pictures,
            info.title.isEmpty ? nameOf(rel) : info.title,
            one(pictures),
          )
          ..asChapter(info)
          ..about = {...info.data},
      );
      pictures.clear();
    }
    put(FoundKind.pictures, pictures, 3);
    put(FoundKind.files, rest, 2);
    if (other.isNotEmpty) {
      groups.add(
        FoundGroup(rel, FoundKind.other, nameOf(rel), one(other), on: false),
      );
    }
  }
  for (final g in groups) {
    if (g.kind != FoundKind.chapters) continue;
    if (g.items.length > 1 && g.items.every((i) => i.own != null)) {
      // Whole comics of one title: in several languages.
      List<String> all(String k) => {
        for (final i in g.items)
          for (final x in (i.own![k] as List?) ?? const []) '$x',
      }.toList();
      for (final k in const ['langs', 'translators']) {
        if (all(k) case final l when l.isNotEmpty) g.about[k] = l;
      }
      g.nameByLanguage();
    }
    g.items.sort((a, b) => _byChapter(a.chapter!, b.chapter!));
    final mid = g.items[g.items.length ~/ 2];
    g.strip = strips[mid.files.first.path] ?? await _isStrip(mid, boxes);
  }
  groups.sort((a, b) {
    final f = naturalCompare(a.folder, b.folder);
    if (f != 0) return f;
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : naturalCompare(a.title, b.title);
  });
  final differ = await joinTranslations(groups, () => report?.call(count));
  return FoundFolder(root.path, groups, foreign, known, differ: differ);
}

/// A comic is a title by itself here, its pages can be looked at.
bool _whole(FoundGroup g) =>
    g.kind == FoundKind.chapters &&
    g.items.length <= 20 &&
    g.items.every(
      (i) =>
          i.own != null &&
          i.isArchive &&
          !i.isForeign &&
          i.dir == null &&
          i.pages > 2,
    );

/// Puts together the comics of [groups] whose drawings are the same and the
/// language is not. The names help little: a translation has its own. Returns
/// pairs that were looked at and are of different drawings.
Future<Set<(FoundGroup, FoundGroup)>> joinTranslations(
  List<FoundGroup> groups, [
  bool? Function()? go,
]) async {
  final looks = <FoundItem, _Pages>{};
  final differ = <(FoundGroup, FoundGroup)>{};
  Set<String> langs(FoundGroup g) => {
    for (final x in (g.about['langs'] as List?) ?? const []) '$x',
  };
  for (var b = 1; b < groups.length; b++) {
    for (var a = 0; a < b; a++) {
      final g = groups[a], o = groups[b];
      if (!_whole(g) || !_whole(o)) continue;
      final p = g.items.first, q = o.items.first;
      final lg = langs(g), lo = langs(o);
      // Of one language: the same thing twice, for the user to look at.
      if (lg.isEmpty && lo.isEmpty || lg.intersection(lo).isNotEmpty) continue;
      // Both tell a name in common, the original one as a rule.
      if (_oneWork(g, o)) {
        g.joinLanguage(o);
        groups.removeAt(b);
        b--;
        break;
      }
      if ((p.pages - q.pages).abs() > 3) continue;
      if (go?.call() == false) return differ;
      final same = await (looks[p] ??= _Pages(
        p,
      )).sameAs(looks[q] ??= _Pages(q));
      if (same == null) continue;
      if (!same) {
        differ.add((g, o));
        continue;
      }
      g.joinLanguage(o);
      groups.removeAt(b);
      b--;
      break;
    }
  }
  return differ;
}

/// Who made it is known of both, and nobody made the two of them.
bool ofOthers(Map a, Map b) {
  Set<String> who(Map m) => {
    for (final x in [m['author'], ...(m['artists'] as List?) ?? const []])
      for (final s in '${x ?? ''}'.split(RegExp(r'[,;&+/()\[\]]')))
        if (titleKey(s) case final k
            when k.isNotEmpty && k != titleKey(manyAuthors))
          k,
  };
  final x = who(a), y = who(b);
  // «Кано» and «Kano» may well be one.
  bool cyrillic(Set<String> l) => l.any((s) => s.contains(RegExp('[а-я]')));
  return x.isNotEmpty &&
      y.isNotEmpty &&
      cyrillic(x) == cyrillic(y) &&
      x.intersection(y).isEmpty;
}

/// Of one author and with a name in common, each in its own language.
bool _oneWork(FoundGroup a, FoundGroup b) {
  Set<String> names(FoundGroup g) => {
    titleKey(g.title),
    for (final x in (g.about['aliases'] as List?) ?? const []) titleKey('$x'),
  }.where((k) => k.length > 1).toSet();
  final x = titleKey('${a.about['author'] ?? ''}');
  final y = titleKey('${b.about['author'] ?? ''}');
  return x.isNotEmpty && x == y && names(a).intersection(names(b)).isNotEmpty;
}

/// The comic here of which [i] is a translation, by its drawings; those
/// behind a lock are not told of.
Future<Node?> _translated(Vault v, FoundItem i, bool Function() stop) async {
  final langs = {for (final x in (i.own!['langs'] as List?) ?? const []) '$x'};
  if (langs.isEmpty || !i.isArchive || i.isForeign || i.pages < 3) return null;
  final its = _Pages(i);
  for (final n in v.everyNote) {
    if (n.data['template'] != 'title' || v.isBehindLock(n)) continue;
    final had = {for (final x in (n.data['langs'] as List?) ?? const []) '$x'};
    if (had.intersection(langs).isNotEmpty) continue;
    final list = chaptersOf(n);
    final c = list.where((c) => !c.away).firstOrNull;
    // A comic of many chapters is a series: its chapters go by numbers.
    if (c == null ||
        list.length > 1 && list.any((c) => c.number.isNotEmpty) ||
        (c.pages - i.pages).abs() > 3) {
      continue;
    }
    if (stop()) return null;
    if (await its.sameAs(_Pages.of(c.pages, () => sealed(v, c.att))) ?? false) {
      return n;
    }
  }
  return null;
}

/// Pages of a comic, looked at as they are asked for.
class _Pages {
  final int length;
  final ByteSource Function() _open;
  PageZip? _zip;
  final _looks = <int, FrameLook?>{};
  _Pages.of(this.length, this._open);
  _Pages(FoundItem item)
    : this.of(item.pages, () => FileSource(item.files.single.readable));

  Future<FrameLook?> _at(int i) async {
    if (_looks.containsKey(i)) return _looks[i];
    try {
      final z = _zip ??= await PageZip.open(_open());
      return _looks[i] = await FrameLook.of(await z.read(z.pages()[i]));
    } catch (_) {
      return _looks[i] = null;
    }
  }

  /// The same drawings, whatever is written on them; null = not known. One
  /// of the two may have a page more: a cover, thanks of who translated.
  Future<bool?> sameAs(_Pages o) async {
    final n = length < 5 ? length : 5;
    final at = {for (var i = 0; i < n; i++) ((i + 0.5) * length / n).floor()};
    var seen = 0;
    for (final shift in const [0, 1, -1, 2, -2, 3, -3]) {
      var same = 0, both = 0;
      for (final i in at) {
        final j = i + shift;
        if (j < 0 || j >= o.length) continue;
        final p = await _at(i), q = await o._at(j);
        if (p == null || q == null) continue;
        both++;
        if (fieldsAlike(p, q) > sameFields ||
            layOver(p, q).score >= sameDrawing) {
          same++;
        }
      }
      if (both > seen) seen = both;
      if (both > 1 && same * 3 >= both * 2) return true;
    }
    return seen < 2 ? null : false;
  }
}

int _byChapter(ChapterName a, ChapterName b) => compareChapters(
  Chapter(id: '', volume: a.volume, number: a.number, name: a.name),
  Chapter(id: '', volume: b.volume, number: b.number, name: b.name),
);

/// «2023» alone is a year of photos, not a chapter.
bool _isYear(ChapterName n) {
  final v = int.tryParse(n.number) ?? 0;
  return n.title.isEmpty && v >= 1900 && v < 2100;
}

/// Folders where all sorts of things lie: their names name nothing.
const _heaps = {
  'download', 'downloads', 'documents', 'загрузки', 'документы', 'файлы', //
  'telegram', 'telegram documents', 'comics', 'комиксы', 'манга', 'manga',
  'bluetooth', 'whatsapp documents', '0', '',
};

/// The phone's own folders called as the phone calls them.
String folderTitle(String path) => switch (p.basename(path)) {
  'Download' => 'Загрузки',
  'Pictures' => 'Изображения',
  'Documents' => 'Документы',
  'Movies' => 'Видео',
  'Music' => 'Музыка',
  '0' => 'Телефон',
  final s => s,
};

/// Chapters in an archive: itself, or each folder of pages inside it.
Future<List<FoundItem>> _lookInto(FoundFile f, Iterable<String> authors) async {
  final PageZip z;
  try {
    z = await PageZip.open(FileSource(f.file));
  } catch (_) {
    return const [];
  }
  return _chaptersIn(z, f, await comicInfoIn(z, authors: authors));
}

List<FoundItem> _chaptersIn(PageZip z, FoundFile f, [ComicInfo? info]) {
  final pages = z.pages();
  final all = z.entries.where((e) => !e.name.endsWith('/')).length;
  if (pages.isEmpty || pages.length * 2 < all || pages.first.locked) {
    return const [];
  }
  final base = p.basenameWithoutExtension(f.name);
  final own = isGalleryName(base) ? null : parseChapterName(base);
  final dirs = z.folders;
  if (dirs.length > 1) {
    final names = [
      for (final d in dirs)
        d == '.' ? null : parseChapterName(p.posix.basename(d)),
    ];
    if (names.every((n) => n != null) &&
        {for (final n in names) '${n!.volume}:${n.number}'}.length ==
            dirs.length) {
      return [
        for (final (i, d) in dirs.indexed)
          FoundItem(
            [f],
            chapter: (
              title: names[i]!.title.isEmpty
                  ? own?.title ?? base
                  : names[i]!.title,
              volume: names[i]!.volume,
              number: names[i]!.number,
              name: names[i]!.name,
            ),
            dir: d,
            pages: z.pages(d).length,
            info: info?.whole ?? true ? null : info,
          ),
      ];
    }
  }
  return [
    FoundItem(
      [f],
      chapter: own ?? (title: '', volume: '', number: '', name: base),
      pages: pages.length,
      info: info,
    ),
  ];
}

Future<bool> _isStrip(FoundItem i, Unboxer? boxes) async {
  Directory? d;
  try {
    if (i.isArchive) {
      var f = i.files.single.file;
      if (i.isForeign) {
        d = await Directory.systemTemp.createTemp('notty_strip');
        final zip = File(p.join(d.path, 'a.zip'));
        await boxes!.toZip(f, zip);
        f = zip;
      }
      return await _stripIn(await PageZip.open(FileSource(f)), i.dir);
    }
    final sizes = <(int, int)?>[];
    for (final f in _middle(i.files)) {
      sizes.add(imageSize(await f.file.readAsBytes()));
    }
    return looksLikeStrip(sizes);
  } catch (_) {
    return false;
  } finally {
    await d?.delete(recursive: true);
  }
}

Future<bool> _stripIn(PageZip z, [String? dir]) async {
  final sizes = <(int, int)?>[];
  for (final e in _middle(z.pages(dir))) {
    sizes.add(await z.sizeOf(e));
  }
  return looksLikeStrip(sizes);
}

/// Up to five from the middle: the first and last are covers and notices.
List<T> _middle<T>(List<T> l) =>
    l.length <= 5 ? l : l.sublist(l.length ~/ 2 - 2, l.length ~/ 2 + 3);

// --------------------------------------------------------------- taking in

class TakenIn {
  int chapters = 0;
  int files = 0;

  /// Chapters and files that were here already.
  int repeats = 0;

  /// The comics these are in.
  final repeatsIn = <String>{};
  final failed = <String>[];

  /// Files copied and compared with the copy, byte by byte.
  final sources = <FoundFile>[];

  /// Here too, but not byte by byte: comics drawn out of their PDFs, photos
  /// made lighter.
  final changed = <FoundFile>[];

  /// Chapters that came: the title and the chapter.
  final fresh = <(String, String)>[];

  /// Where it went: the first title or note.
  String? firstNode;
  bool stopped = false;
}

/// The folder [g] is put into, from the chosen one. A folder with one thing
/// in it is that thing, not a folder around it.
String _placeOf(FoundGroup g, List<FoundGroup> live) {
  final alone =
      g.folder.isNotEmpty &&
      !live.any(
        (o) =>
            o != g &&
            (o.folder == g.folder && !_sameNote(o, g) ||
                o.folder.startsWith('${g.folder}/')),
      ) &&
      (g.kind != FoundKind.chapters ||
          // Its own file names it, not the folder.
          g.items.length == 1 && (g.items.single.info?.whole ?? false) ||
          titleKey(g.title) == titleKey(p.posix.basename(g.folder)));
  if (!alone) return g.folder;
  final d = p.posix.dirname(g.folder);
  return d == '.' ? '' : d;
}

/// Of several folders of one author the one with most in it.
Node? _fullest(Vault v, List<Node> folders) {
  Node? best;
  var most = -1;
  for (final f in folders) {
    final n = v.notesUnder(f.id).length;
    if (n > most) (best, most) = (f, n);
  }
  return best;
}

/// The author's folder a comic goes to; no [folder] = it is to be made.
typedef AuthorShelf = ({String author, Node? folder});

/// Which comics of [found] go into folders of their authors: those of whom
/// two or more come at once, or who has a folder already, wherever it is; one
/// behind a password is passed by. [into] null = home; [fresh]: the name of a
/// folder that will be made for it all there.
Map<FoundGroup, AuthorShelf> authorShelves(
  Vault v,
  FoundFolder found,
  String? into, {
  String? fresh,
}) {
  final live = [
    for (final g in found.groups)
      if (g.chosen.isNotEmpty) g,
  ];
  final out = <FoundGroup, AuthorShelf>{};
  final by = <String, List<FoundGroup>>{};
  for (final g in live) {
    if (g.kind != FoundKind.chapters || g.to != null) continue;
    final a = titleKey('${g.about['author'] ?? ''}');
    // A book of many lies where it is put; folders of its people point to it.
    if (a == titleKey(manyAuthors)) continue;
    if (a.isEmpty || titleFor(v, g.title, by: g.about) != null) continue;
    (by['${_placeOf(g, live)}/$a'] ??= []).add(g);
  }
  for (final MapEntry(:key, value: l) in by.entries) {
    final author = '${l.first.about['author']}'.trim(), a = titleKey(author);
    final rel = key.substring(0, key.lastIndexOf('/'));
    // It lies in the author's folder as it is.
    if (rel.split('/').any((s) => titleKey(s) == a)) continue;
    var there = fresh == null;
    var at = into;
    for (final s in rel.split('/')) {
      if (s.isEmpty || !there) continue;
      final n = _child(v, at, s, (n) => n.isFolder);
      n == null ? there = false : at = n.id;
    }
    if (titleKey(fresh ?? '') == a ||
        v
            .path(at)
            .any(
              (f) => titleKey(f.str('author')) == a || titleKey(f.title) == a,
            )) {
      continue;
    }
    final own = there
        ? v
              .children(at)
              .where(
                (f) =>
                    f.isFolder &&
                    !v.isClosed(f) &&
                    (titleKey(f.str('author')) == a || titleKey(f.title) == a),
              )
              .firstOrNull
        : null;
    // From behind a password nothing is put where anyone sees it.
    final open = !v.path(at).any((f) => isSecret(v, f));
    final folder =
        own ?? (open ? _fullest(v, authorFolders(v, author, most: 20)) : null);
    if (folder == null && l.length < 2) continue;
    for (final g in l) {
      out[g] = (author: author, folder: folder);
    }
  }
  return out;
}

/// Where [groups] go: [into] is the folder of the app, null = home. With
/// [title] all of it goes into that title, whatever the files are called.
/// [byAuthor]: comics go as [authorShelves] says.
Future<TakenIn> takeIn(
  Vault v,
  FoundFolder found,
  String? into,
  Directory temp, {
  void Function(String line, double share)? progress,
  bool Function()? stopped,
  PdfToZip? draw,
  Future<File> Function(File photo)? small,
  Future<void> Function(FoundFile f)? onTaken,
  Future<void> Function(FoundFile f)? onExact,
  Node? title,
  Unboxer? boxes,
  bool byAuthor = false,
}) async {
  final r = TakenIn();
  FoundFile? unboxed;
  Future<void> dropBox() async {
    final z = unboxed?.zip;
    unboxed?.zip = null;
    unboxed = null;
    if (z != null && await z.exists()) await z.delete();
  }

  // Told at once: files that came from a computer go one by one, so that
  // they are never on the phone twice all together.
  final told = <String>{};
  Future<void> tell(Iterable<FoundFile> l) async {
    for (final f in l) {
      if (told.add(f.path)) await onTaken?.call(f);
    }
  }

  // Kept here byte for byte: the original may go ([onExact]).
  final exact = <String>{};
  Future<void> tellExact(Iterable<FoundFile> l) async {
    for (final f in l) {
      if (exact.add(f.path)) await onExact?.call(f);
    }
  }

  final all = found.chosenBytes;
  var done = 0;
  final folders = <String, String?>{'': into};
  final live = [
    for (final g in found.groups)
      if (g.chosen.isNotEmpty) g,
  ];

  Future<String?> folderFor(String rel) async {
    if (folders.containsKey(rel)) return folders[rel];
    final d = p.posix.dirname(rel);
    final parent = await folderFor(d == '.' ? '' : d);
    final name = p.posix.basename(rel);
    final was = _child(v, parent, name, (n) => n.isFolder);
    final n = was ?? await v.createNode(NodeType.folder, parent, title: name);
    return folders[rel] = n.id;
  }

  final shelves = byAuthor && title == null
      ? authorShelves(v, found, into)
      : const <FoundGroup, AuthorShelf>{};
  final made = <String, String>{};
  Future<String?> shelfFor(FoundGroup g, String? parent) async {
    final s = shelves[g];
    if (s == null) return parent;
    if (s.folder case final f?) return f.id;
    final key = '$parent/${titleKey(s.author)}';
    if (made[key] case final id?) return id;
    final n = await v.createNode(NodeType.folder, parent, title: s.author);
    // What comes into it later is of this author too.
    n.data['author'] = s.author;
    await v.save(n, touch: false);
    return made[key] = n.id;
  }

  bool stop() => r.stopped = stopped?.call() ?? false;
  void step(String line, int bytes) =>
      progress?.call(line, all == 0 ? 0 : (done + bytes) / all);

  /// Copied, encrypted and read back.
  Future<({String id, int size})> copy(File f, String line) async {
    final got = await v.importFile(
      f,
      onPart: (d, _) {
        step(line, d);
        return !(stopped?.call() ?? false);
      },
    );
    if (!await v.sameContent(f, got.id)) {
      await v.store.deleteAttachment(got.id);
      throw const CorruptDataException('копия не совпала');
    }
    return got;
  }

  for (final g in live) {
    if (stop()) break;
    final given = g.to ?? title;
    final parent = given != null ? null : await folderFor(_placeOf(g, live));
    if (g.kind == FoundKind.chapters) {
      final t =
          given ??
          titleFor(v, g.title, by: g.about) ??
          (g.items.every((i) => i.own != null)
              ? _byOtherName(v, g) ?? await _translated(v, g.chosen.first, stop)
              : null) ??
          await v.createNode(
            NodeType.note,
            await shelfFor(g, parent),
            title: g.title,
            template: 'title',
          );
      if (t.str('kind').isEmpty) t.data['kind'] = g.strip ? 'Манхва' : 'Манга';
      // What is written there already stays as it is.
      if (given == null) {
        fillAbout(t.data, {...g.about}..remove('tags'));
        if (t.tags.isEmpty) {
          t.tags = [
            for (final x in (g.about['tags'] as List?) ?? const []) '$x',
          ];
        }
        fillFromFolders(v, t);
      }
      r.firstNode ??= t.id;
      final used = <String, int>{};
      for (final i in g.chosen) {
        if (stop()) break;
        var n = i.chapter!;
        if (given != null && _madeUp(found, i)) {
          n = (title: '', volume: '', number: '', name: n.title);
        }
        var c = Chapter(
          id: newId(),
          volume: n.volume,
          number: n.number,
          name: n.name,
          strip: g.strip,
        );
        if (used[c.key] case final b? when b != i.bytes) {
          // Another thing under the same number («Кит 1» of two groups put
          // together): it keeps its file's name, not lost as a repeat.
          c = Chapter(
            id: c.id,
            name: p.basenameWithoutExtension(i.files.first.name),
            strip: g.strip,
          );
        }
        // A translation of a comic that is here: not the same chapter 1.
        final lang = ((i.own?['langs'] as List?) ?? const []).join(', ');
        if (given == null && lang.isNotEmpty && c.number == '1') {
          final list = chaptersOf(t);
          final its = [
            for (final x in (t.data['langs'] as List?) ?? const []) '$x',
          ];
          // A series goes by its numbers.
          if (list.isNotEmpty &&
              !its.contains(lang) &&
              (list.length == 1 || list.every((o) => o.number.isEmpty)) &&
              !await _same(v, i, list.first)) {
            final one = list.first;
            if (list.length == 1 && its.length == 1 && one.name.isEmpty) {
              setChapters(t, [
                one.renamed(volume: '', number: '', name: its.single),
              ]);
            }
            c = Chapter(id: c.id, name: lang, strip: g.strip);
          }
        }
        if (given == null && lang.isNotEmpty) {
          final keys = titleKeys(t);
          final names = [
            g.title,
            for (final x in (i.own!['aliases'] as List?) ?? const []) '$x',
          ].where((x) => !keys.contains(titleKey(x)));
          if (names.isNotEmpty) {
            t.data['aliases'] = [
              ...(t.data['aliases'] as List?) ?? const [],
              ...names,
            ];
          }
          t.data['langs'] = {
            for (final x in (t.data['langs'] as List?) ?? const []) '$x',
            for (final x in i.own!['langs'] as List) '$x',
          }.toList();
        }
        used[c.key] = i.bytes;
        final line = '${g.title} · ${c.label}';
        var had = chaptersOf(t)
            .where((o) => o.of.isEmpty && o.key == c.key)
            .firstOrNull;
        if (given == null && had == null && i.own != null) {
          // One of the languages, here since before under another name.
          for (final o in chaptersOf(t)) {
            if (!o.away && await _same(v, i, o)) had = o;
          }
        }
        if (given != null && (had == null || !had.away)) {
          // The same file under another number: renamed here since.
          for (final o in chaptersOf(t)) {
            if (!o.away && await _same(v, i, o)) had = o;
          }
          // «Chapter 1» of another name is not the chapter 1 there is.
          if (had != null &&
              had.pages != i.pages &&
              !titleKeys(t).contains(titleKey(g.title)) &&
              !await _same(v, i, had)) {
            c = Chapter(
              id: c.id,
              name: p.basenameWithoutExtension(i.files.first.name),
              strip: g.strip,
            );
            had = chaptersOf(t)
                .where((o) => o.of.isEmpty && o.key == c.key)
                .firstOrNull;
          }
        }
        if (given == null &&
            had != null &&
            !had.away &&
            i.own != null &&
            !await _same(v, i, had)) {
          // A whole comic of the same name with other pages: not lost as a
          // repeat, it lies beside under the name of its file.
          final file = p.basenameWithoutExtension(i.files.first.name);
          final list = chaptersOf(t);
          had = null;
          for (final o in list) {
            if (!o.away && await _same(v, i, o)) had = o;
          }
          if (had == null) {
            var name = file;
            for (var k = 2; list.any((o) => o.name == name); k++) {
              name = '$file ($k)';
            }
            c = Chapter(id: c.id, name: name, strip: g.strip);
          }
        }
        if (had != null && !had.away) {
          r.repeats++;
          r.repeatsIn.add(t.id);
          if (await _same(v, i, had)) {
            r.sources.addAll(i.files);
            if (i.dir == null) {
              await tell(i.files);
              if (!i.isPdf && !i.isForeign) await tellExact(i.files);
            }
          }
          done += i.bytes;
          continue;
        }
        File? made;
        try {
          File source;
          if (i.isForeign && i.files.single.zip == null) {
            await dropBox();
            final f = unboxed = i.files.single;
            f.zip = File(p.join(temp.path, 'box_${newId()}.zip'));
            step('$line · распаковываю', 0);
            await boxes!.toZip(f.file, f.zip!);
          }
          if (i.isArchive && i.dir == null) {
            source = i.files.single.readable;
          } else {
            source = made = File(p.join(temp.path, 'ch_${newId()}.zip'));
            if (i.isPdf) {
              if (draw == null) throw UnsupportedError('pdf');
              await draw(i.files.single.file, made, (s) {
                step('$line · рисую страницы', (i.bytes * s).round());
                return !(stopped?.call() ?? false);
              });
            } else {
              await _pack(i, made);
            }
          }
          final got = await copy(source, line);
          await putChapter(
            v,
            t,
            had ?? c
              ..pages = i.pages
              ..strip = g.strip,
            got,
          );
          r.fresh.add((t.id, (had ?? c).id));
          r.chapters++;
          (i.isPdf || i.isForeign ? r.changed : r.sources).addAll(i.files);
          if (i.dir == null) {
            await tell(i.files);
            if (!i.isPdf && !i.isForeign) await tellExact(i.files);
          }
        } on FileStoppedException {
          r.stopped = true;
        } catch (_) {
          r.failed.add(i.files.first.path);
        } finally {
          if (made != null && await made.exists()) await made.delete();
        }
        done += i.bytes;
      }
      if (r.stopped) break;
      await _takeFiles(
        v,
        t,
        g.covers,
        copy,
        r,
        gallery: true,
        small: small,
        tell: tell,
        tellExact: tellExact,
      );
      if (t.data['photoId'] == null && t.gallery.isEmpty) {
        await firstPageCover(v, t, temp);
      }
    } else {
      final name = g.title;
      final n =
          given ??
          _child(v, parent, name, (n) => n.type == NodeType.note) ??
          await v.createNode(NodeType.note, parent, title: name);
      r.firstNode ??= n.id;
      await _takeFiles(
        v,
        n,
        [for (final i in g.chosen) ...i.files],
        copy,
        r,
        gallery: given == null && g.kind == FoundKind.pictures,
        stop: stop,
        small: small,
        tell: tell,
        tellExact: tellExact,
        after: (f) => done += f.size,
      );
      if (r.stopped) break;
    }
  }
  await dropBox();
  // An archive with several chapters may go only when all of them came.
  final bad = r.failed.toSet();
  final left = {
    for (final g in found.groups)
      for (final i in g.items)
        if (i.dir != null && !(g.on && i.on)) i.files.single.path,
  };
  final once = <String>{};
  r.sources.removeWhere(
    (f) =>
        bad.contains(f.path) ||
        left.contains(f.path) ||
        r.stopped &&
            found.groups.any(
              (g) => g.items.any(
                (i) => i.dir != null && i.files.single.path == f.path,
              ),
            ) ||
        !once.add(f.path),
  );
  await tell(r.sources);
  await tellExact(r.sources);
  return r;
}

/// Pictures and files of a folder go into one note.
bool _sameNote(FoundGroup a, FoundGroup b) =>
    a.kind != FoundKind.chapters &&
    b.kind != FoundKind.chapters &&
    a.title.trim() == b.title.trim();

Node? _child(Vault v, String? parent, String name, bool Function(Node) fits) =>
    v.all
        .where(
          (n) =>
              n.parentId == parent &&
              !n.isTrashed &&
              fits(n) &&
              n.data['template'] == null &&
              n.title.trim() == name.trim(),
        )
        .firstOrNull;

/// A comic without a number was called chapter 1, being a title by itself:
/// among the chapters of another it is not that.
bool _madeUp(FoundFolder found, FoundItem i) {
  final n = i.chapter!;
  if (n.number != '1' || n.title.isEmpty || i.dir != null) return false;
  final at = p.posix.dirname(i.files.first.path);
  final s = i.isArchive || i.isPdf
      ? p.basenameWithoutExtension(i.files.single.name)
      : p.posix.basename(at == '.' ? found.path : at);
  return parseChapterName(s) == null && splitSeries(s) == null;
}

/// All the names of a title, as [titleKey] has them.
Set<String> titleKeys(Node n) => {
  for (final s in [
    n.title,
    ...n.title.split(RegExp(r'\s+/\s+')),
    for (final a in (n.data['aliases'] as List?) ?? const []) '$a',
  ])
    titleKey(s),
};

/// The comic here that has another name of [g], if it is not of someone else.
Node? _byOtherName(Vault v, FoundGroup g) {
  final by = titleKey('${g.about['author'] ?? ''}');
  for (final x in (g.about['aliases'] as List?) ?? const []) {
    final n = titleFor(v, '$x');
    final its = titleKey(n?.str('author') ?? '');
    if (n != null && by.isNotEmpty && by == its) return n;
  }
  return null;
}

/// The title [name] speaks of, if it is here: by its name or another one.
/// [by]: what is known of who made it: one of somebody else is not it.
Node? titleFor(Vault v, String name, {Map? by}) {
  final key = titleKey(name);
  if (key.isEmpty) return null;
  final all = [
    for (final n in v.everyNote)
      if (n.data['template'] == 'title' &&
          !v.isBehindLock(n) &&
          const {'', 'Манга', 'Манхва'}.contains(n.str('kind')) &&
          titleKeys(n).contains(key) &&
          !(by != null && ofOthers(n.data, by)))
        n,
  ];
  return all.where((n) => chaptersOf(n).isNotEmpty).firstOrNull ??
      all.firstOrNull;
}

/// The pages of [c] are [got] from now on; a new one joins the others.
Future<void> putChapter(
  Vault v,
  Node t,
  Chapter c,
  ({String id, int size}) got,
) async {
  final z = await PageZip.open(sealed(v, got.id));
  final list = chaptersOf(t);
  final fresh = !list.any((o) => o.id == c.id);
  list.removeWhere((o) => o.id == c.id);
  // Ticked in the title before the file came («прочитано 80»).
  final no = int.tryParse(c.number);
  if (fresh &&
      no != null &&
      c.volume.isEmpty &&
      isRead(t) &&
      isWatched(t, no)) {
    c.read = true;
  }
  c
    ..att = got.id
    ..size = got.size
    ..pages = z.pages().length;
  t.attachments.add(
    Attachment(
      id: got.id,
      kind: AttachmentKind.file,
      name: '${c.label}.cbz',
      size: got.size,
      createdAt: v.clock(),
    ),
  );
  setChapters(t, [...list, c]);
  await v.save(t);
}

SealedSource sealed(Vault v, String id) =>
    SealedSource(v.cipher, v.store.attachmentFile(id));

/// The same archive again (a repeat may be deleted from the phone too).
Future<bool> _same(Vault v, FoundItem i, Chapter had) async =>
    i.isArchive &&
    !i.isForeign &&
    i.dir == null &&
    i.files.single.size == had.size &&
    await v.sameContent(i.files.single.file, had.att);

Future<void> _pack(FoundItem i, File out) async {
  final z = await ZipOut.create(out);
  var whole = false;
  try {
    if (i.isArchive) {
      final from = await PageZip.open(FileSource(i.files.single.readable));
      for (final e in from.pages(i.dir)) {
        await z.addBytes(p.posix.basename(e.name), await from.read(e));
      }
    } else {
      for (final f in i.files) {
        await z.addFile(f.name, f.file);
      }
    }
    whole = true;
  } finally {
    await z.close(whole: whole);
  }
}

Future<void> _takeFiles(
  Vault v,
  Node n,
  List<FoundFile> files,
  Future<({String id, int size})> Function(File, String) copy,
  TakenIn r, {
  required bool gallery,
  required Future<void> Function(Iterable<FoundFile>) tell,
  required Future<void> Function(Iterable<FoundFile>) tellExact,
  Future<File> Function(File photo)? small,
  bool Function()? stop,
  void Function(FoundFile f)? after,
}) async {
  for (final f in files) {
    if (stop?.call() ?? false) return;
    File? made;
    try {
      var file = f.file, name = f.name, size = f.size;
      if (small != null && kindOfName(f.name) == AttachmentKind.image) {
        final c = await small(f.file);
        if (c.path != f.file.path) {
          made = file = c;
          name = '${p.basenameWithoutExtension(name)}${p.extension(c.path)}';
          size = await c.length();
        }
      }
      final had = n.attachments
          .where((a) => a.name == name && a.size == size && a.hasBlob)
          .firstOrNull;
      if (had != null && await v.sameContent(file, had.id)) {
        r.repeats++;
      } else {
        final got = await copy(file, name);
        await v.attachAll(n, [
          Attachment(
            id: got.id,
            kind: kindOfName(name),
            name: name,
            size: got.size,
            createdAt: v.clock(),
            madeAt: await madeAtOf(f.file),
          ),
        ], gallery: gallery);
        r.files++;
      }
      (made == null ? r.sources : r.changed).add(f);
      await tell([f]);
      if (made == null) await tellExact([f]);
    } on FileStoppedException {
      r.stopped = true;
      return;
    } catch (_) {
      r.failed.add(f.path);
    } finally {
      if (made != null && await made.exists()) await made.delete();
    }
    after?.call(f);
  }
}

/// [f] as the poster of [t]. Not an edit: the note keeps its date.
Future<void> keepCover(Vault v, Node t, File f, [String? name]) async {
  final got = await v.importFile(f);
  t.attachments.add(
    Attachment(
      id: got.id,
      kind: AttachmentKind.image,
      name: name ?? 'Обложка${p.extension(f.path)}',
      size: got.size,
      createdAt: v.clock(),
    ),
  );
  t.gallery = [...t.gallery, got.id];
  t.data['coverMade'] = true;
  await v.save(t, touch: false);
}

/// A title without a picture gets the first page of its first chapter.
Future<void> firstPageCover(Vault v, Node t, Directory temp) async {
  final c = chaptersOf(t).where((c) => !c.away).firstOrNull;
  if (c == null) return;
  File? f;
  try {
    final z = await PageZip.open(sealed(v, c.att));
    for (final e in z.pages().take(3)) {
      final s = await z.sizeOf(e);
      if (s == null || s.$2 > s.$1 * 2) continue;
      f = File(p.join(temp.path, 'cover_${newId()}'));
      await f.writeAsBytes(await z.read(e));
      await keepCover(v, t, f, 'Обложка${p.extension(e.name)}');
      return;
    }
  } catch (_) {
    // No cover, then.
  } finally {
    if (f != null && await f.exists()) await f.delete();
  }
}

// ---------------------------------------------------------- looked at before

/// The phone folders an app folder was filled from, and what came from each
/// (path inside it → size and time).
Map<String, Map<String, String>> phoneFoldersOf(Node? n) => {
  if (n?.data['phone'] case final Map m)
    for (final MapEntry(:key, :value) in m.entries)
      if (value is Map)
        '$key': {for (final e in value.entries) '${e.key}': '${e.value}'},
};

void rememberPhoneFolder(Node n, String path, Iterable<FoundFile> taken) {
  final all = phoneFoldersOf(n);
  final seen = all[path] ??= {};
  for (final f in taken) {
    seen[f.path] = f.stamp;
  }
  n.data['phone'] = all;
}

/// The originals that were copied go from the phone; one changed since then
/// stays. How many went and how many did not.
Future<(int, int)> deleteOriginals(Iterable<FoundFile> files) async {
  var gone = 0, left = 0;
  for (final f in files) {
    try {
      final s = await f.file.stat();
      final same =
          s.size == f.size &&
          s.modified.millisecondsSinceEpoch ~/ 1000 == f.time;
      if (!same) throw const FileSystemException('изменился');
      await f.file.delete();
      gone++;
    } catch (_) {
      left++;
    }
  }
  return (gone, left);
}
