/// Chapters gathered into files to keep elsewhere (a Telegram chat, a cloud)
/// and taken back from them later. With a password nothing inside can be
/// read without it; without one it is a zip of ordinary .cbz chapters.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import 'common_data.dart' show commonFieldsOfAll, fillFromFolders;
import 'folder_pack.dart' show packIterations;
import 'manga.dart';
import 'models.dart';
import 'page_zip.dart';
import 'phone_folder.dart';
import 'vault.dart';

const _about = 'notty-manga.json';
const _format = 'notty-manga';

/// Telegram takes files up to 2 GB.
int archiveFileLimit = 1900 << 20;

class ArchiveInfo {
  final bool locked;
  final int chapters;
  final Map<String, dynamic> _j;
  final PageZip _zip;
  ArchiveInfo._(this._zip, this._j)
    : locked = _j['locked'] == true,
      chapters = (_j['count'] as num?)?.toInt() ?? 0;
}

/// What [f] is, when it was made by [archiveChapters]; null otherwise.
Future<ArchiveInfo?> readArchive(File f) async {
  try {
    final z = await PageZip.open(FileSource(f));
    final e = z.entries.where((e) => e.name == _about).firstOrNull;
    if (e == null || e.size > 16 << 20) return null;
    final j = jsonDecode(utf8.decode(await z.read(e)));
    if (j is! Map || j['format'] != _format) return null;
    return ArchiveInfo._(z, j.cast<String, dynamic>());
  } catch (_) {
    return null;
  }
}

/// [name] as a file may be called anywhere.
String safeFileName(String name) {
  final s = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return s.length > 80 ? s.substring(0, 80).trim() : s;
}

String _span(List<Chapter> l) {
  final a = l.first, b = l.last;
  if (a.number.isEmpty || b.number.isEmpty) return '${l.length} гл';
  final v = a.volume.isEmpty || a.volume == b.volume ? '' : '${a.volume}-';
  return a == b ? a.number : '$v${a.number}–${b.number}';
}

/// What is known of [t] besides its chapters, should it be deleted before
/// they come back: who made it, of what kind, its tags; with [whole] all that
/// is written there, which a file open to anyone must not tell.
Map<String, dynamic> _aboutOf(Vault v, Node t, {required bool whole}) {
  final n = t.clone();
  fillFromFolders(v, n);
  const own = {
    'chapters', 'chOrder', 'mangaAt', 'relations', 'lock', //
    'template', 'lid', 'packBase', 'packAt', 'anchor',
  };
  final common = {for (final f in commonFieldsOfAll) f.key};
  // Pictures stay behind, and what shows them with them.
  final files = [for (final a in n.attachments) a.id];
  return {
    'data': {
      for (final e in n.data.entries)
        if (whole ? !own.contains(e.key) : common.contains(e.key))
          if (jsonEncode(e.value) case final s when !files.any(s.contains))
            e.key: e.value,
    },
    'tags': n.tags,
  };
}

/// Chapters [ids] of [t] as files in [out], each no longer than
/// [archiveFileLimit]. [password] '' = readable by anyone. The files and
/// which chapters each holds.
Future<List<(File, List<String>)>> archiveChapters(
  Vault v,
  Node t,
  Set<String> ids,
  Directory out,
  Directory temp, {
  required String password,
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  final list = [
    for (final c in chaptersOf(t))
      if (ids.contains(c.id) && !c.away) c,
  ];
  // A chapter is never cut in two: what does not fit begins the next file.
  final parts = <List<Chapter>>[];
  var room = 0;
  for (final c in list) {
    final need = c.size + 4096;
    if (parts.isEmpty || need > room) {
      parts.add([]);
      room = archiveFileLimit;
    }
    parts.last.add(c);
    room -= need;
  }
  final all = list.fold(0, (a, c) => a + c.size);
  var done = 0;
  final files = <(File, List<String>)>[];
  final work = Directory(p.join(temp.path, 'arch_${newId()}'));
  await work.create(recursive: true);
  var whole = false;
  try {
    for (final part in parts) {
      final f = File(
        p.join(
          out.path,
          '${safeFileName(t.displayTitle)} ${_span(part)}'
          '${password.isEmpty ? '.zip' : '.notty'}',
        ),
      );
      final z = await ZipOut.create(f);
      files.add((f, [for (final c in part) c.id]));
      var closed = false;
      try {
        final about = <String, dynamic>{
          'format': _format,
          'version': 1,
          'locked': password.isNotEmpty,
          'count': part.length,
        };
        final names = <String>{};
        String nameOf(int i, Chapter c) {
          if (password.isNotEmpty) return '${i + 1}.bin';
          var n = safeFileName(c.label);
          if (!names.add(n)) names.add(n = '$n ($i)');
          return '$n.cbz';
        }

        final lines = [
          for (final (i, c) in part.indexed)
            {
              ...c.toJson()
                ..remove('att')
                ..remove('sent'),
              'file': nameOf(i, c),
            },
        ];
        final body = {
          'title': t.title,
          'titleId': t.id,
          'kind': t.str('kind'),
          'about': _aboutOf(v, t, whole: password.isNotEmpty),
          'chapters': lines,
        };
        Cipher? lock;
        if (password.isEmpty) {
          about.addAll(body);
        } else {
          final salt = randomBytes(16);
          lock = await Cipher.fromBytes(
            await Cipher.deriveKey(password, salt, packIterations),
          );
          about['salt'] = base64Encode(salt);
          about['iterations'] = packIterations;
          about['body'] = base64Encode(
            await lock.encryptString(jsonEncode(body)),
          );
        }
        await z.addBytes(
          _about,
          Uint8List.fromList(utf8.encode(jsonEncode(about))),
        );
        for (final (i, c) in part.indexed) {
          if (stopped?.call() ?? false) throw const FileStoppedException();
          progress?.call(c.label, all == 0 ? 0 : done / all);
          final plain = File(p.join(work.path, 'plain'));
          await v.exportAttachment(c.att, plain);
          if (lock == null) {
            await z.addFile('${lines[i]['file']}', plain);
          } else {
            final sealedFile = File(p.join(work.path, 'sealed'));
            await lock.encryptFile(plain, sealedFile);
            await z.addFile('${lines[i]['file']}', sealedFile);
          }
          done += c.size;
        }
        closed = true;
        await z.close();
      } finally {
        if (!closed) await z.close(whole: false);
      }
    }
    whole = true;
    return files;
  } finally {
    await work.delete(recursive: true);
    if (!whole) {
      for (final (f, _) in files) {
        if (await f.exists()) await f.delete();
      }
    }
  }
}

typedef Returned = ({Node title, int back, int fresh, int had});

/// Chapters of an archive back in their places; a title no longer here is
/// made anew. Throws [WrongPasswordException].
Future<Returned> takeBack(
  Vault v,
  ArchiveInfo a,
  Directory temp, {
  String password = '',
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  Cipher? lock;
  Map<String, dynamic> body = a._j;
  if (a.locked) {
    lock = await Cipher.fromBytes(
      await Cipher.deriveKey(
        password,
        base64Decode('${a._j['salt']}'),
        // A spoiled number must not hang the phone.
        ((a._j['iterations'] as num?)?.toInt() ?? packIterations).clamp(
          1,
          5000000,
        ),
      ),
    );
    body = (jsonDecode(
      await lock.decryptString(base64Decode('${a._j['body']}')),
    ) as Map).cast<String, dynamic>();
  }
  final name = '${body['title'] ?? ''}';
  final own = v.get('${body['titleId']}');
  // Taken into another note since: they come back there.
  final sent = {
    for (final l in (body['chapters'] as List?) ?? const [])
      if (l is Map) '${l['id']}',
  };
  final now = [
    for (final n in v.everyNote)
      if (!v.isBehindLock(n) && chaptersOf(n).any((c) => sent.contains(c.id)))
        n,
  ];
  var t = own != null && !own.isTrashed && (now.isEmpty || now.contains(own))
      ? own
      : now.firstOrNull ?? titleFor(v, name);
  if (t == null) {
    t = await v.createNode(NodeType.note, null, title: name, template: 'title');
    final kind = '${body['kind'] ?? ''}';
    t.data['kind'] = kind.isEmpty ? 'Манга' : kind;
    if (body['about'] case {'data': final Map d, 'tags': final List g}) {
      t.data.addAll(jsonClone(d.cast<String, dynamic>()));
      t.tags = [...g.whereType<String>()];
      await v.save(t);
    }
  }
  var back = 0, fresh = 0, had = 0;
  final lines = [
    for (final l in (body['chapters'] as List?) ?? const [])
      if (l is Map) l,
  ];
  for (final (i, l) in lines.indexed) {
    if (stopped?.call() ?? false) break;
    final c = Chapter.fromJson(l);
    progress?.call(c.label, i / lines.length);
    final there = chaptersOf(t);
    final here =
        there.where((o) => o.id == c.id).firstOrNull ??
        // Not one that the archive holds by itself: another version.
        chapterLike(there.where((o) => !lines.any((x) => x['id'] == o.id)), c);
    if (here != null && !here.away) {
      had++;
      continue;
    }
    final e = a._zip.entries.where((e) => e.name == l['file']).firstOrNull;
    if (e == null) throw const CorruptDataException('в файле не все главы');
    final raw = File(p.join(temp.path, 'back_${newId()}'));
    final plain = File('${raw.path}.zip');
    try {
      await a._zip.copyTo(e, raw);
      if (lock == null) {
        await raw.rename(plain.path);
      } else {
        await lock.decryptFile(raw, plain);
      }
      // Opened before it takes its place: a spoiled one must not.
      await PageZip.open(FileSource(plain));
      final got = await v.importFile(plain);
      await putChapter(v, t, here ?? c, got);
      here == null ? fresh++ : back++;
    } finally {
      for (final f in [raw, plain]) {
        if (await f.exists()) await f.delete();
      }
    }
  }
  return (title: t, back: back, fresh: fresh, had: had);
}

/// The files with [ids] were handed to another app at [when].
Future<void> markSent(Vault v, Node t, Set<String> ids, DateTime when) async {
  final list = chaptersOf(t);
  for (final c in list) {
    if (ids.contains(c.id)) c.sent = when.millisecondsSinceEpoch;
  }
  setChapters(t, list);
  await v.save(t, touch: false);
}

/// Takes the pages of [ids] off the phone; their lines stay. Only chapters
/// that were sent. How many bytes it gave.
Future<int> freeChapters(Vault v, Node t, Set<String> ids) async {
  final list = chaptersOf(t);
  final gone = <String>[];
  var bytes = 0;
  for (final c in list) {
    if (!ids.contains(c.id) || c.away || c.sent == 0) continue;
    gone.add(c.att);
    bytes += c.size;
    c.att = '';
  }
  // The lines first: a chapter must not point at a file that is gone.
  setChapters(t, list);
  await v.save(t, touch: false);
  for (final id in gone) {
    await v.removeAttachment(t, id, touch: false);
  }
  return bytes;
}

/// Chapters [ids] go for good, with their pages.
Future<void> deleteChapters(Vault v, Node t, Set<String> ids) async {
  final list = chaptersOf(t);
  final gone = [
    for (final c in list)
      if (ids.contains(c.id)) ...[if (!c.away) c.att, ...c.words.values],
  ];
  setChapters(t, [
    for (final c in list)
      // A new cutting of a chapter that is gone is a chapter by itself.
      if (!ids.contains(c.id)) ids.contains(c.of) ? (c..of = '') : c,
  ]);
  await v.save(t);
  for (final id in gone) {
    await v.removeAttachment(t, id);
  }
}
