/// A folder of the phone taken into the vault: what lies there is looked
/// through, sorted into titles with chapters, pictures and other files, and
/// copied (encrypted) under the same folders.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import '../core/image_size.dart';
import '../core/natural_sort.dart';
import 'episodes.dart';
import 'title_parts.dart';
import 'manga.dart';
import 'models.dart';
import 'page_zip.dart';
import 'vault.dart';

const _archives = {'.zip', '.cbz'};

/// Archives that cannot be looked into here.
const _foreign = {'.rar', '.cbr', '.7z', '.cb7'};
const _videos = {'.mp4', '.mkv', '.webm', '.mov', '.avi', '.3gp', '.m4v'};
const _sounds = {
  '.mp3',
  '.m4a',
  '.ogg',
  '.opus',
  '.flac',
  '.wav',
  '.aac',
  '.wma',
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
};
const _pictures = {'.heic', '.heif'};

AttachmentKind kindOfName(String name) {
  final e = p.extension(name).toLowerCase();
  if (isPageName(name) || _pictures.contains(e)) return AttachmentKind.image;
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
  const FoundFile(this.path, this.file, this.size, this.time);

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
  bool on = true;
  FoundItem(this.files, {this.chapter, this.dir, this.pages = 0});

  int get bytes => files.fold(0, (a, f) => a + f.size);
  bool get isArchive =>
      files.length == 1 &&
      _archives.contains(p.extension(files.single.name).toLowerCase());
}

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
      items.every((i) => !i.isArchive);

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
  void asChapter() {
    final files = [for (final i in items) ...i.files];
    final n = parseChapterName(title);
    items
      ..clear()
      ..add(
        FoundItem(
          files,
          chapter: n ?? (title: title, volume: '', number: '1', name: ''),
          pages: files.length,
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
  const FoundFolder(this.path, this.groups, this.foreign, this.known);

  int get chosenBytes => [
    for (final g in groups)
      for (final i in g.chosen) i.bytes,
  ].fold(0, (a, b) => a + b);
}

/// Looks through [root] with everything under it. [seen]: what was taken
/// before, by path. [report] hears how many files were found so far; its
/// false stops (null comes back).
Future<FoundFolder?> scanFolder(
  Directory root, {
  Map<String, String> seen = const {},
  bool Function(int files)? report,
}) async {
  final by = <String, List<FoundFile>>{};
  var known = 0, count = 0, foreign = 0;
  Future<bool> walk(Directory d, String rel, int depth) async {
    final subs = <Directory>[];
    try {
      await for (final e in d.list(followLinks: false)) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          // Other apps' own folders are closed even to a permitted app.
          if (rel.isEmpty && name == 'Android') continue;
          subs.add(e);
        } else if (e is File) {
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
      if (!await walk(s, rel.isEmpty ? name : '$rel/$name', depth + 1)) {
        return false;
      }
    }
    return true;
  }

  if (!await walk(root, '', 0)) return null;

  final groups = <FoundGroup>[];
  String nameOf(String rel) =>
      rel.isEmpty ? folderTitle(root.path) : p.posix.basename(rel);
  FoundGroup chapters(String rel, String title) {
    final key = titleKey(title);
    return groups.firstWhere(
      (g) =>
          g.folder == rel &&
          g.kind == FoundKind.chapters &&
          titleKey(g.title) == key,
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
    if (key.isEmpty || !value.every((f) => isPageName(f.name))) continue;
    if (value.length < 2) continue;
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
    if (paged[rel] case final n?) {
      final from = up(rel);
      chapters(
        from,
        n.title.isEmpty ? nameOf(from) : n.title,
      ).items.add(FoundItem(files, chapter: n, pages: files.length));
      continue;
    }
    final pictures = <FoundFile>[];
    final rest = <FoundFile>[];
    final other = <FoundFile>[];
    for (final f in files) {
      final ext = p.extension(f.name).toLowerCase();
      if (_foreign.contains(ext)) {
        foreign++;
        other.add(f);
      } else if (_archives.contains(ext)) {
        final found = await _lookInto(f);
        if (found.isEmpty) {
          other.add(f);
          continue;
        }
        for (final i in found) {
          final t = i.chapter!.title;
          chapters(rel, t.isEmpty ? nameOf(rel) : t).items.add(i);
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
    if (pictures.isNotEmpty) {
      groups.add(
        FoundGroup(rel, FoundKind.pictures, nameOf(rel), one(pictures)),
      );
    }
    if (rest.isNotEmpty) {
      groups.add(FoundGroup(rel, FoundKind.files, nameOf(rel), one(rest)));
    }
    if (other.isNotEmpty) {
      groups.add(
        FoundGroup(rel, FoundKind.other, nameOf(rel), one(other), on: false),
      );
    }
  }
  for (final g in groups) {
    if (g.kind != FoundKind.chapters) continue;
    g.items.sort((a, b) => _byChapter(a.chapter!, b.chapter!));
    g.strip = await _isStrip(g.items[g.items.length ~/ 2]);
  }
  groups.sort((a, b) {
    final f = naturalCompare(a.folder, b.folder);
    if (f != 0) return f;
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : naturalCompare(a.title, b.title);
  });
  return FoundFolder(root.path, groups, foreign, known);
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
Future<List<FoundItem>> _lookInto(FoundFile f) async {
  final PageZip z;
  try {
    z = await PageZip.open(FileSource(f.file));
  } catch (_) {
    return const [];
  }
  final pages = z.pages();
  final all = z.entries.where((e) => !e.name.endsWith('/')).length;
  if (pages.isEmpty || pages.length * 2 < all || pages.first.locked) {
    return const [];
  }
  final base = p.basenameWithoutExtension(f.name);
  final own = parseChapterName(base);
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
          ),
      ];
    }
  }
  return [
    FoundItem(
      [f],
      chapter: own ?? (title: '', volume: '', number: '', name: base),
      pages: pages.length,
    ),
  ];
}

Future<bool> _isStrip(FoundItem i) async {
  try {
    if (i.isArchive) {
      final z = await PageZip.open(FileSource(i.files.single.file));
      return await _stripIn(z, i.dir);
    }
    final sizes = <(int, int)?>[];
    for (final f in _middle(i.files)) {
      sizes.add(imageSize(await f.file.readAsBytes()));
    }
    return looksLikeStrip(sizes);
  } catch (_) {
    return false;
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
  final failed = <String>[];

  /// Files copied and compared with the copy, byte by byte.
  final sources = <FoundFile>[];

  /// Where it went: the first title or note.
  String? firstNode;
  bool stopped = false;
}

/// Where [groups] go: [into] is the folder of the app, null = home.
Future<TakenIn> takeIn(
  Vault v,
  FoundFolder found,
  String? into,
  Directory temp, {
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  final r = TakenIn();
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

  // A folder with one thing in it is that thing, not a folder around it.
  bool alone(FoundGroup g) =>
      g.folder.isNotEmpty &&
      !live.any(
        (o) =>
            o != g &&
            (o.folder == g.folder && !_sameNote(o, g) ||
                o.folder.startsWith('${g.folder}/')),
      ) &&
      (g.kind != FoundKind.chapters ||
          titleKey(g.title) == titleKey(p.posix.basename(g.folder)));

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
    final parent = await folderFor(
      alone(g)
          ? (p.posix.dirname(g.folder) == '.' ? '' : p.posix.dirname(g.folder))
          : g.folder,
    );
    if (g.kind == FoundKind.chapters) {
      final t =
          titleFor(v, g.title) ??
          await v.createNode(
            NodeType.note,
            parent,
            title: g.title,
            template: 'title',
          );
      if (t.str('kind').isEmpty) t.data['kind'] = g.strip ? 'Манхва' : 'Манга';
      r.firstNode ??= t.id;
      for (final i in g.chosen) {
        if (stop()) break;
        final n = i.chapter!;
        final c = Chapter(
          id: newId(),
          volume: n.volume,
          number: n.number,
          name: n.name,
          strip: g.strip,
        );
        final line = '${g.title} · ${c.label}';
        final had = chaptersOf(t).where((o) => o.key == c.key).firstOrNull;
        if (had != null && !had.away) {
          r.repeats++;
          r.sources.addAll(await _same(v, i, had) ? i.files : const []);
          done += i.bytes;
          continue;
        }
        File? made;
        try {
          File source;
          if (i.isArchive && i.dir == null) {
            source = i.files.single.file;
          } else {
            source = made = File(p.join(temp.path, 'ch_${newId()}.zip'));
            await _pack(i, made);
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
          r.chapters++;
          r.sources.addAll(i.files);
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
      await _takeFiles(v, t, g.covers, copy, r, gallery: true);
      if (t.data['photoId'] == null && t.gallery.isEmpty) {
        await _firstPage(v, t, temp);
      }
    } else {
      final name = g.title;
      final n =
          _child(v, parent, name, (n) => n.type == NodeType.note) ??
          await v.createNode(NodeType.note, parent, title: name);
      r.firstNode ??= n.id;
      await _takeFiles(
        v,
        n,
        [for (final i in g.chosen) ...i.files],
        copy,
        r,
        gallery: g.kind == FoundKind.pictures,
        stop: stop,
        after: (f) => done += f.size,
      );
      if (r.stopped) break;
    }
  }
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
  return r;
}

/// Pictures and files of a folder go into one note.
bool _sameNote(FoundGroup a, FoundGroup b) =>
    a.kind != FoundKind.chapters && b.kind != FoundKind.chapters;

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

/// The title [name] speaks of, if it is here: by its name or another one.
Node? titleFor(Vault v, String name) {
  final key = titleKey(name);
  if (key.isEmpty) return null;
  final all = [
    for (final n in v.allNotes())
      if (n.data['template'] == 'title' &&
          !v.isBehindLock(n) &&
          const {'', 'Манга', 'Манхва'}.contains(n.str('kind')) &&
          [
            n.title,
            ...n.title.split(RegExp(r'\s+/\s+')),
            for (final a in (n.data['aliases'] as List?) ?? const []) '$a',
          ].any((s) => titleKey(s) == key))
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
    i.dir == null &&
    i.files.single.size == had.size &&
    await v.sameContent(i.files.single.file, had.att);

Future<void> _pack(FoundItem i, File out) async {
  final z = await ZipOut.create(out);
  var whole = false;
  try {
    if (i.isArchive) {
      final from = await PageZip.open(FileSource(i.files.single.file));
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
  bool Function()? stop,
  void Function(FoundFile f)? after,
}) async {
  for (final f in files) {
    if (stop?.call() ?? false) return;
    try {
      final had = n.attachments
          .where((a) => a.name == f.name && a.size == f.size && a.hasBlob)
          .firstOrNull;
      if (had != null && await v.sameContent(f.file, had.id)) {
        r.repeats++;
      } else {
        final got = await copy(f.file, f.name);
        await v.attachAll(n, [
          Attachment(
            id: got.id,
            kind: kindOfName(f.name),
            name: f.name,
            size: got.size,
            createdAt: v.clock(),
          ),
        ], gallery: gallery);
        r.files++;
      }
      r.sources.add(f);
    } on FileStoppedException {
      r.stopped = true;
      return;
    } catch (_) {
      r.failed.add(f.path);
    }
    after?.call(f);
  }
}

/// A title without a picture gets the first page of its first chapter.
Future<void> _firstPage(Vault v, Node t, Directory temp) async {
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
      final got = await v.importFile(f);
      await v.attachAll(t, [
        Attachment(
          id: got.id,
          kind: AttachmentKind.image,
          name: 'Обложка${p.extension(e.name)}',
          size: got.size,
          createdAt: v.clock(),
        ),
      ], gallery: true);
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
