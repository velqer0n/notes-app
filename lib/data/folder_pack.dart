import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import 'custom_templates.dart';
import 'models.dart';
import 'pack_merge.dart';
import 'pack_resume.dart';
import 'pack_update.dart';
import 'templates.dart';
import 'vault.dart';

/// A folder packed into one file to move to another phone or give to a
/// friend: its notes, subfolders and photos, encrypted with a password of
/// its own (not the vault's).
///
/// Inside the zip: `pack.json` (salt, iterations, check), `nodes.bin`
/// (the nodes, encrypted) and `files/<id>.bin` (attachments, encrypted
/// with the pack key). A file that several notes share is stored once:
/// `same` in the body maps the other attachment ids to the stored one.
const packExtension = 'notty';
const _format = 'notty-folder';

/// Key-derivation rounds for new packs (tests lower it).
int packIterations = 150000;

class PackInfo {
  final String title;
  final int notes;
  final int files;

  /// Bytes of the files inside, and of the largest one: what the phone
  /// needs free to take them in.
  final int bytes;
  final int largest;

  /// The pack's own description, by which a loading cut off is found.
  final Map<String, dynamic> meta;

  /// A small correction: only what differs from the pack it corrects.
  final bool fix;
  const PackInfo(
    this.title,
    this.notes,
    this.files, {
    this.bytes = 0,
    this.largest = 0,
    this.fix = false,
    this.meta = const {},
  });

  /// Free space needed: the files as stored, one of them unpacked and
  /// decrypted on the way, and a margin.
  int get spaceNeeded => bytes + largest * 2 + 100 * 1024 * 1024;
}

/// A correction for a pack that is not here (or not all of it): [missing]
/// of its files are in neither.
class PackNeedsWholeException implements Exception {
  final int missing;
  const PackNeedsWholeException(this.missing);
}

/// What an import did.
class PackReport {
  int added = 0;
  int updated = 0;

  /// Notes the new pack no longer has: put in the trash, or kept because
  /// the user worked on them.
  int removed = 0;
  int kept = 0;
}

/// The import was stopped; what it had stored is taken out again.
class PackStoppedException implements Exception {
  const PackStoppedException();
}

/// Everything under [folder] that goes into the pack: the folder itself,
/// open subfolders and their notes (not trashed, not behind a lock).
List<Node> packContents(Vault v, Node folder) {
  final out = <Node>[folder];
  void walk(String id) {
    for (final n in v.all) {
      if (n.parentId != id || n.isTrashed) continue;
      if (n.isFolder && v.needsUnlock(n)) continue;
      out.add(n);
      if (n.isFolder) walk(n.id);
    }
  }

  walk(folder.id);
  return out;
}

Future<File> exportFolder(
  Vault v,
  Node folder,
  String password,
  File target,
  Directory temp, {
  int? iterations,
  // For packs that get updated: all notes are here (those an earlier one
  // had and this one lacks go), what the pack before it brought, and the
  // files the receiver has already.
  bool complete = false,
  Map<String, dynamic>? base,
  Set<String> known = const {},
}) async {
  iterations ??= packIterations;
  final nodes = packContents(v, folder);
  final salt = randomBytes(16);
  final cipher = await Cipher.fromBytes(
    await Cipher.deriveKey(password, salt, iterations),
  );
  final work = Directory(
    p.join(temp.path, 'pack_${DateTime.now().microsecondsSinceEpoch}'),
  );
  await work.create(recursive: true);
  try {
    await Directory(p.join(work.path, 'files')).create();
    var files = 0;
    final stored = <String, String>{}; // content hash -> attachment id
    final same = <String, String>{};
    final sha = <String, String>{};
    var fix = false;
    for (final n in nodes) {
      for (final a in n.attachments) {
        // A file several notes show is one file.
        if (!a.hasBlob || sha.containsKey(a.id)) continue;
        final plain = File(p.join(work.path, 'plain.tmp'));
        try {
          await v.exportAttachment(a.id, plain);
          final hash = base64Encode(Sha256.of(await plain.readAsBytes()));
          sha[a.id] = hash;
          if (known.contains(hash)) {
            fix = true;
            continue;
          }
          final first = stored[hash];
          if (first != null) {
            same[a.id] = first;
            continue;
          }
          stored[hash] = a.id;
          await cipher.encryptFile(
            plain,
            File(p.join(work.path, 'files', '${a.id}.bin')),
          );
          files++;
        } catch (_) {
          // A missing blob is left out; the note keeps its other content.
        } finally {
          if (await plain.exists()) await plain.delete();
        }
      }
    }
    final body = jsonEncode({
      'root': folder.id,
      'nodes': [
        for (final n in nodes)
          n.toJson()
            ..['attachments'] = [
              for (final a in n.attachments)
                // The untouched file of an edited one stays here.
                a.toJson()
                  ..remove('orig')
                  ..remove('origName')
                  ..remove('origSize')
                  ..remove('was'),
            ],
      ],
      if (same.isNotEmpty) 'same': same,
      'sha': sha,
      if (complete) 'complete': true,
      'base': ?base,
      // Own templates the notes use, so they look the same elsewhere.
      'templates': [
        for (final t in customTemplates)
          if (nodes.any((n) => n.data['template'] == t.id)) t.toJson(),
      ],
    });
    await File(p.join(work.path, 'nodes.bin'))
        .writeAsBytes(await cipher.encryptString(body));
    await File(p.join(work.path, 'pack.json')).writeAsString(
      jsonEncode({
        'format': _format,
        'version': 1,
        'title': folder.displayTitle,
        'notes': nodes.length - 1,
        'files': files + same.length,
        if (fix) 'fix': true,
        'salt': base64Encode(salt),
        'iterations': iterations,
      }),
    );
    if (await target.exists()) await target.delete();
    final enc = ZipFileEncoder();
    enc.create(target.path, level: ZipFileEncoder.store);
    await enc.addFile(File(p.join(work.path, 'pack.json')), 'pack.json');
    await enc.addFile(File(p.join(work.path, 'nodes.bin')), 'nodes.bin');
    // Each goes once it is in the zip: gigabytes are not kept twice.
    for (final f in await Directory(
      p.join(work.path, 'files'),
    ).list().toList()) {
      if (f is! File) continue;
      await enc.addFile(f, 'files/${p.basename(f.path)}');
      await f.delete();
    }
    await enc.close();
    return target;
  } finally {
    await work.delete(recursive: true);
  }
}

class NotAPackException implements Exception {
  const NotAPackException();
  @override
  String toString() => 'Это не файл папки Notty';
}

/// The same pack is being loaded already.
class PackBusyException implements Exception {
  const PackBusyException();
  @override
  String toString() => 'Этот файл уже загружается';
}

/// Unpacks [pack] into a new folder under [temp], file by file from disk:
/// a pack with videos can be larger than the phone's memory. With [only],
/// just that entry (the pack's description).
Future<Directory> _unpack(
  File pack,
  Directory temp, {
  String? only,
  Directory? into,
}) async {
  final dir =
      into ??
      Directory(
        p.join(temp.path, 'unpack_${DateTime.now().microsecondsSinceEpoch}'),
      );
  await dir.create(recursive: true);
  InputFileStream? input;
  try {
    input = InputFileStream(pack.path);
    final zip = ZipDecoder().decodeStream(input);
    for (final f in zip.files) {
      if (!f.isFile) continue;
      final name = p.normalize(f.name);
      if (name.startsWith('..') || p.isAbsolute(name)) continue;
      if (only != null && name != only) continue;
      final out = File(p.join(dir.path, name));
      await out.parent.create(recursive: true);
      final sink = OutputFileStream(out.path);
      f.writeContent(sink);
      await sink.close();
    }
  } catch (_) {
    await input?.close();
    input = null;
    if (into == null) await dir.delete(recursive: true);
    throw const NotAPackException();
  } finally {
    await input?.close();
  }
  return dir;
}

/// Copies a stored (not compressed) entry of the zip to [out] in pieces:
/// a clip of a gigabyte never sits in memory whole. False when the entry
/// is compressed or its header looks wrong (then it is read the usual way).
Future<bool> _copyStored(
  RandomAccessFile raf,
  ZipFileHeader h,
  File out,
) async {
  if (h.compressionMethod != 0 || h.generalPurposeBitFlag & 1 != 0) {
    return false;
  }
  await raf.setPosition(h.localHeaderOffset);
  final local = await raf.read(30);
  if (local.length < 30 ||
      local[0] != 0x50 ||
      local[1] != 0x4b ||
      local[2] != 0x03 ||
      local[3] != 0x04) {
    return false;
  }
  final nameLen = local[26] | local[27] << 8;
  final extraLen = local[28] | local[29] << 8;
  await raf.setPosition(h.localHeaderOffset + 30 + nameLen + extraLen);
  final sink = out.openWrite();
  try {
    var left = h.compressedSize;
    while (left > 0) {
      final chunk = await raf.read(left < 1 << 20 ? left : 1 << 20);
      if (chunk.isEmpty) throw const NotAPackException();
      sink.add(chunk);
      left -= chunk.length;
    }
  } finally {
    await sink.close();
  }
  return true;
}

Future<Map<String, dynamic>> _meta(Directory dir) async {
  try {
    final m = jsonDecode(
      await File(p.join(dir.path, 'pack.json')).readAsString(),
    );
    if (m is Map<String, dynamic> && m['format'] == _format) return m;
  } catch (_) {}
  throw const NotAPackException();
}

/// Title and counts, without the password (for the confirmation).
Future<PackInfo> readPackInfo(File pack, Directory temp) async {
  var bytes = 0, largest = 0;
  final input = InputFileStream(pack.path);
  try {
    for (final f in ZipDecoder().decodeStream(input).files) {
      if (!f.isFile || !f.name.startsWith('files/')) continue;
      bytes += f.size;
      if (f.size > largest) largest = f.size;
    }
  } catch (_) {
    throw const NotAPackException();
  } finally {
    await input.close();
  }
  final dir = await _unpack(pack, temp, only: 'pack.json');
  try {
    final m = await _meta(dir);
    return PackInfo(
      '${m['title'] ?? ''}',
      (m['notes'] as num?)?.toInt() ?? 0,
      (m['files'] as num?)?.toInt() ?? 0,
      bytes: bytes,
      largest: largest,
      fix: m['fix'] == true,
      meta: m,
    );
  } finally {
    await dir.delete(recursive: true);
  }
}

/// Whether [password] opens the pack: told before the loading starts. A pack
/// broken in another way passes, the loading says what is wrong with it.
Future<bool> packOpens(File pack, String password, Directory temp) async {
  Directory? dir;
  try {
    dir = await _unpack(pack, temp, only: 'pack.json');
    await _unpack(pack, temp, only: 'nodes.bin', into: dir);
    final m = await _meta(dir);
    final cipher = await Cipher.fromBytes(
      await Cipher.deriveKey(
        password,
        base64Decode('${m['salt']}'),
        (m['iterations'] as num).toInt(),
      ),
    );
    await cipher.decrypt(
      await File(p.join(dir.path, 'nodes.bin')).readAsBytes(),
    );
    return true;
  } on WrongPasswordException {
    return false;
  } catch (_) {
    return true;
  } finally {
    if (dir != null && await dir.exists()) await dir.delete(recursive: true);
  }
}

/// Puts the packed folder into [parentId] as new notes (new ids, so the
/// same pack can be imported twice). Links between the packed notes are
/// kept; links to notes that were not in the pack are dropped.
/// Throws [WrongPasswordException] / [NotAPackException].
Future<Node> importFolder(
  Vault v,
  File pack,
  String password,
  String? parentId,
  Directory temp, {
  void Function(PackReport)? report,
  // Files taken in so far, of all (a big pack takes minutes).
  void Function(int done, int all)? progress,
  bool Function()? stopped,
  // Each new file while it lies unpacked.
  Future<void> Function(Attachment a, File plain)? onFile,
}) async {
  // Only the notes are unpacked at once; each file comes out of the zip
  // when its turn comes, so a pack of gigabytes needs no second copy.
  final dir = await _unpack(pack, temp, only: 'pack.json');
  await _unpack(pack, temp, only: 'nodes.bin', into: dir);
  PackResume? resume;
  InputFileStream? input;
  try {
    final m = await _meta(dir);
    final cipher = await Cipher.fromBytes(
      await Cipher.deriveKey(
        password,
        base64Decode('${m['salt']}'),
        (m['iterations'] as num).toInt(),
      ),
    );
    final body = jsonDecode(
      await cipher.decryptString(
        await File(p.join(dir.path, 'nodes.bin')).readAsBytes(),
      ),
    ) as Map<String, dynamic>;
    final raw = [
      for (final n in body['nodes'] as List) (n as Map).cast<String, dynamic>(),
    ];
    final rootOld = '${body['root']}';
    // A pack that adds to a title the user has: its notes that are
    // already here keep their ids and are merged, not copied.
    final match = matchPack(v, raw, rootOld);
    // What came in before the loading was cut off (the password is right).
    final log = resume = await PackResume.of(v, m);
    if (!PackResume.running.add(log.file.path)) {
      resume = null;
      throw const PackBusyException();
    }
    // New ids for every node and attachment.
    final ids = <String, String>{};
    final same = ((body['same'] as Map?) ?? const {}).cast<String, Object?>();
    final sha = ((body['sha'] as Map?) ?? const {}).cast<String, Object?>();
    // The same content is one file for all its notes: one already on the
    // phone is used as it is.
    final byContent = <String, String>{};
    final here = <String>{};
    final takenBefore = <String>{};
    if (sha.isNotEmpty) {
      for (final (s, a) in [
        for (final n in v.all)
          for (final a in n.attachments) (a.sha, a),
        // One the user edited stands for what it was.
        for (final n in v.all)
          for (final a in n.attachments) (a.was, a),
        for (final t in v.media.trash) (t.attachment.sha, t.attachment),
      ]) {
        if (s == null || byContent.containsKey(s)) continue;
        if (!await v.store.attachmentFile(a.id).exists()) continue;
        byContent[s] = a.id;
        here.add(a.id);
      }
    }
    for (final j in raw) {
      ids['${j['id']}'] = match.existing['${j['id']}']?.id ?? newId();
      final inNote = <String>{};
      // The same picture again, one file with the first: shown once.
      final again = <Object?>[];
      for (final a in (j['attachments'] as List?) ?? const []) {
        if (a is! Map || a['id'] == null) continue;
        final old = '${a['id']}';
        final s = sha[old];
        if (s != null) a['sha'] = s;
        if (ids[old] case final id?) {
          if (!inNote.add(id)) again.add(a);
          continue;
        }
        final content = '${s ?? same[old] ?? old}';
        final known = byContent[content];
        if (known != null && inNote.add(known)) {
          ids[old] = known;
        } else {
          // One taken in before keeps the name it has here.
          final was = log.done[same[old] ?? old];
          inNote.add(
            ids[old] = was != null && inNote.add(was) && takenBefore.add(was)
                ? was
                : newId(),
          );
          byContent.putIfAbsent(content, () => ids[old]!);
        }
      }
      if (again.isNotEmpty) {
        j['attachments'] = [
          for (final a in j['attachments'] as List)
            if (!again.any((x) => identical(x, a))) a,
        ];
      }
    }
    final nodeIds = {for (final j in raw) ids['${j['id']}']!};
    final mergedIds = {for (final n in match.existing.values) n.id};
    Object? remap(Object? x) => switch (x) {
      String s => ids[s] ?? s,
      List l => [for (final e in l) remap(e)],
      Map mm => {for (final e in mm.entries) '${e.key}': remap(e.value)},
      _ => x,
    };
    final nodes = <Node>[];
    for (final j in raw) {
      final isRoot = j['id'] == rootOld;
      final r = (remap(j) as Map).cast<String, dynamic>();
      if (isRoot) r['parentId'] = parentId;
      final n = Node.fromJson(r);
      final shown = n.gallery;
      if (shown.toSet().length < shown.length) {
        n.gallery = shown.toSet().toList();
      }
      // Relations to notes that stayed behind are dropped.
      final rels = n.data['relations'];
      if (rels is List) {
        final kept = [
          for (final e in rels)
            if (e is Map && nodeIds.contains(e['targetId'])) e,
        ];
        if (kept.isEmpty) {
          n.data.remove('relations');
        } else {
          n.data['relations'] = kept;
        }
      }
      markFromPack(n);
      if (isRoot) {
        n.starred = false;
        n.pinned = false;
      }
      nodes.add(n);
    }
    // What the pack brings is written down in its notes, so the next one
    // tells it from what the user changes meanwhile.
    final fresh = {for (final n in nodes) n.id: n};
    final rootNew = ids[rootOld]!;
    String parentOf(Node n) => n.parentId == rootNew
        ? ''
        : (fresh[n.parentId] ?? v.get(n.parentId))?.title ?? '';
    String? lidOf(String id) =>
        (fresh[id] ?? v.get(id))?.data['lid'] as String?;
    for (final n in nodes) {
      if (n.data['lid'] is! String) continue;
      n.data[packBaseKey] = packTrace(n, parent: parentOf(n), lidOf: lidOf);
    }
    final before = body['base'] as Map?;
    bool ofPack(Node into, Node n) =>
        n.data['lid'] is String &&
        (into.data['lid'] == n.data['lid'] ||
            (into.data['lid'] == null && into.data['anchor'] == true));
    final liked = {
      ...v.media.favorites,
      for (final al in v.media.albums)
        for (final r in al.items) r.att,
    };
    bool merge(Node into, Node n) {
      final base = before?[n.data['lid']] as Map?;
      if (!ofPack(into, n) ||
          // Changed, and nothing says what the pack had written.
          (into.data[packBaseKey] == null &&
              base?['n'] == null &&
              !packUntouched(into))) {
        return mergeInto(into, n);
      }
      updateFromPack(
        into,
        n,
        before: base,
        liked: liked,
        parentOf: parentOf,
        lidOf: lidOf,
      );
      return true;
    }

    await v.mergeOwnTemplates(
      ((body['templates'] as List?) ?? const [])
          .map(customTemplateFromJson)
          .whereType<NoteTemplate>(),
    );
    // Which files are wanted: those of new notes, and of notes already
    // here what the merge takes in (tried on a copy first).
    final wanted = <String>{
      for (final n in nodes)
        if (!mergedIds.contains(n.id))
          for (final a in n.attachments) a.id,
    };
    for (final n in nodes.where((n) => mergedIds.contains(n.id))) {
      final into = v.get(n.id);
      if (into == null) continue;
      final trial = Node.fromJson(
        (jsonDecode(jsonEncode(into.toJson())) as Map).cast<String, dynamic>(),
      );
      merge(trial, n);
      final had = {for (final a in into.attachments) a.id};
      for (final a in trial.attachments) {
        if (!had.contains(a.id)) wanted.add(a.id);
      }
    }
    wanted.removeAll(here);
    // Attachment blobs first, so no note points at a missing file.
    final newOf = <String, String>{};
    for (final e in ids.entries) {
      newOf.putIfAbsent(e.value, () => e.key);
    }
    final entries = <String, ArchiveFile>{};
    input = InputFileStream(pack.path);
    final decoder = ZipDecoder();
    for (final f in decoder.decodeStream(input).files) {
      if (f.isFile && f.name.startsWith('files/')) {
        entries[p.basenameWithoutExtension(f.name)] = f;
      }
    }
    final headers = <String, ZipFileHeader>{
      for (final h in decoder.directory.fileHeaders)
        if (h.filename.startsWith('files/'))
          p.basenameWithoutExtension(h.filename): h,
    };
    final files = {
      for (final n in nodes)
        for (final a in n.attachments) a.id: a,
    };
    final raf = await pack.open();
    final jobs = [
      for (final id in wanted)
        if (newOf[id] case final old?)
          if (entries[same[old] ?? old] case final f?) (id, f),
    ];
    if (m['fix'] == true) {
      // Only files are missed here, not links between notes.
      final blobs = {
        for (final n in nodes)
          for (final a in n.attachments)
            if (a.hasBlob) a.id,
      };
      final missing =
          wanted.intersection(blobs).length -
          jobs.where((j) => blobs.contains(j.$1)).length;
      if (missing > 0) {
        await raf.close();
        throw PackNeedsWholeException(missing);
      }
    }
    final enc = File(p.join(dir.path, 'file.tmp'));
    final plain = File(p.join(dir.path, 'plain.tmp'));
    try {
      for (final (i, (id, f)) in jobs.indexed) {
        if (stopped?.call() ?? false) throw const PackStoppedException();
        progress?.call(i, jobs.length);
        if (takenBefore.contains(id)) continue;
        final old = p.basenameWithoutExtension(f.name);
        await log.begin(old, id);
        try {
          final h = headers[p.basenameWithoutExtension(f.name)];
          if (h == null || !await _copyStored(raf, h, enc)) {
            final out = OutputFileStream(enc.path);
            f.writeContent(out);
            await out.close();
            // Let go of what it read, unless another note shares the file.
            if (!jobs.skip(i + 1).any((j) => identical(j.$2, f))) f.clear();
          }
          await cipher.decryptFile(enc, plain);
          if (files[id] case final a? when onFile != null) {
            try {
              await onFile(a, plain);
            } catch (_) {
              // Only a help for later; the file itself comes in anyway.
            }
          }
          await v.storePlainAttachment(plain, id);
          await log.took(old, id);
        } finally {
          if (await enc.exists()) await enc.delete();
          if (await plain.exists()) await plain.delete();
        }
      }
    } finally {
      await raf.close();
    }
    progress?.call(jobs.length, jobs.length);
    if (stopped?.call() ?? false) throw const PackStoppedException();
    final done = PackReport();
    // New notes first: what is updated may move into a new folder.
    final merged = [
      for (final n in nodes)
        if (mergedIds.contains(n.id)) n,
    ];
    final added = [
      for (final n in nodes)
        if (!mergedIds.contains(n.id)) n,
    ];
    await v.insertNodes(_parentsFirst(added));
    done.added = added.length;
    final dropped = <String>{};
    final left = <String>{};
    // Old file → the note it left and the same moment there, cut anew.
    final anew = <String, (String, String)>{};
    for (final n in merged) {
      final into = v.get(n.id);
      if (into == null) continue;
      final had = {for (final a in into.attachments) a.id};
      final loved = [
        for (final a in into.attachments)
          if (liked.contains(a.id)) (a.id, a.kind, a.name),
      ];
      final from = into.parentId;
      if (ofPack(into, n) && !packUntouched(into)) {
        await v.snapshot(into.clone(), minGap: Duration.zero);
      }
      if (merge(into, n)) {
        await v.save(into, touch: false);
        done.updated++;
        dropped.addAll(
          had.difference({for (final a in into.attachments) a.id}),
        );
        for (final (id, kind, name) in loved) {
          if (!dropped.contains(id)) continue;
          for (final a in into.attachments) {
            if (a.kind == kind && a.name == name) {
              anew[id] ??= (into.id, a.id);
              break;
            }
          }
        }
        if (from != null && into.parentId != from) left.add(from);
      }
    }
    final title = match.anchor;
    if (body['complete'] == true && title != null) {
      final lids = {for (final n in nodes) ?n.data['lid']};
      final packs = {for (final l in lids) '$l'.split(':').first};
      for (final n in v.all.toList()) {
        final lid = n.data['lid'];
        if (lid is! String ||
            lids.contains(lid) ||
            !packs.contains(lid.split(':').first) ||
            n.data['sourceId'] != title.id ||
            v.isHidden(n)) {
          continue;
        }
        final base = (n.data[packBaseKey] as Map?)?['a'] as List?;
        final at = n.data['packAt'];
        final mine = n.attachments.any(
          (a) =>
              a.edited ||
              (base != null
                  ? !base.contains(a.id)
                  : at is! int || a.createdAt.millisecondsSinceEpoch > at),
        );
        if (!packUntouched(n) ||
            mine ||
            n.starred ||
            n.pinned ||
            n.attachments.any((a) => liked.contains(a.id))) {
          done.kept++;
          continue;
        }
        if (n.parentId != null) left.add(n.parentId!);
        await v.trash(n.id);
        done.removed++;
      }
    }
    // Folders all of whose notes moved on.
    for (final id in left) {
      if (id != rootNew &&
          !v.all.any((n) => n.parentId == id && !n.isTrashed)) {
        await v.trash(id);
      }
    }
    final gone = dropped.difference(v.usedFiles());
    // Hearts and albums follow inside the note: its title may have changed,
    // and one file may have been shown by several notes.
    anew.removeWhere((id, _) => !gone.contains(id));
    if (anew.isNotEmpty) {
      v.media.moveTo(anew);
      await v.saveMedia();
    }
    for (final id in gone) {
      await v.store.deleteAttachment(id);
    }
    // A pack put in again: albums and hearts move to its new files.
    await v.relinkMedia();
    await log.close();
    // Taken before, and not wanted any more (the user's notes changed).
    for (final id in log.begun.difference(v.usedFiles())) {
      await v.store.deleteAttachment(id);
    }
    report?.call(done);
    return v.get(rootNew)!;
  } finally {
    await input?.close();
    // Stopped or failed: the files taken in stay for the next try, or go
    // after a while ([PackResume.all]).
    if (resume != null) PackResume.running.remove(resume.file.path);
    await dir.delete(recursive: true);
  }
}

List<Node> _parentsFirst(List<Node> nodes) {
  final byId = {for (final n in nodes) n.id: n};
  final out = <Node>[];
  final done = <String>{};
  void add(Node n) {
    if (!done.add(n.id)) return;
    final par = byId[n.parentId];
    if (par != null) add(par);
    out.add(n);
  }

  nodes.forEach(add);
  return out;
}
