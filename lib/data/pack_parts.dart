/// A pack made into parts and read from them.
///
/// Every part is a pack: the description and all the notes, and some of the
/// files. `parts.json` in it says which files lie in which part, so one
/// loaded alone knows what is still to come ([PackWaiting]).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import 'models.dart';
import 'page_zip.dart';
import 'parts.dart';
import 'vault.dart';

const packList = 'parts.json';
const _heads = {'pack.json', 'nodes.bin'};

/// The id a file of a pack goes by.
String _idOf(String name) => p.posix.basenameWithoutExtension(name);

/// One pack, or parts of one, read as a whole.
class PackFiles {
  final List<(File, PageZip, PartMark?)> parts;

  /// Files here whole: id → where their bytes lie, in order.
  final Map<String, List<(PageZip, ZipEntry)>> files;

  /// Files of which only some pieces are here: id → piece → bytes.
  final Map<String, Map<int, (PageZip, ZipEntry)>> pieces;

  /// Part number → the files in it; empty for a pack in one file.
  final Map<int, List<String>> list;
  PackFiles._(this.parts, this.files, this.pieces, this.list);

  PartMark? get mark => parts.first.$3;

  Set<int> get have => {for (final (_, _, m) in parts) ?m?.no};
  List<int> get missing => [
    for (var i = 1; i <= (mark?.of ?? 0); i++)
      if (!have.contains(i)) i,
  ];

  /// Files that lie (or go on) in a part not here.
  Set<String> get absent => {
    for (final i in missing)
      for (final id in list[i] ?? const <String>[])
        if (!files.containsKey(id)) id,
  };

  int get bytes => files.values
      .expand((l) => l)
      .followedBy(pieces.values.expand((m) => m.values))
      .fold(0, (a, x) => a + x.$2.packed);
  int get largest => files.values.fold(0, (a, l) {
    final n = l.fold(0, (b, x) => b + x.$2.packed);
    return n > a ? n : a;
  });

  static Future<PackFiles> open(List<File> given) async {
    final parts = <(File, PageZip, PartMark?)>[];
    for (final f in given) {
      final z = await PageZip.open(FileSource(f));
      parts.add((f, z, PartMark.read(z.comment)));
    }
    if (parts.length > 1) {
      final sets = {for (final (_, _, m) in parts) m?.set};
      if (sets.contains(null)) {
        throw const PartsException('Среди выбранных есть файл не из частей');
      }
      if (sets.length > 1) {
        throw const PartsException('Это части разных файлов');
      }
    }
    final files = <String, List<(PageZip, ZipEntry)>>{};
    final cut = <String, Map<int, (PageZip, ZipEntry)>>{};
    final list = <int, List<String>>{};
    for (final (_, z, m) in parts) {
      for (final e in z.entries) {
        if (e.name == packList && list.isEmpty && m != null) {
          try {
            for (final (i, l)
                in (jsonDecode(utf8.decode(await z.read(e))) as List).indexed) {
              list[i + 1] = [for (final x in l as List) '$x'];
            }
          } catch (_) {}
        }
        if (!e.name.startsWith('files/') || e.isDir) continue;
        if (cutPieceOf(e.name, m) case (final name, final no)?) {
          (cut[_idOf(name)] ??= {})[no] = (z, e);
        } else {
          files[_idOf(e.name)] = [(z, e)];
        }
      }
    }
    final cuts = parts.first.$3?.cuts ?? const {};
    for (final MapEntry(key: name, value: (n, _, _)) in cuts.entries) {
      final id = _idOf(name);
      final l = cut[id];
      if (l == null || l.length < n) continue;
      files[id] = [for (var i = 1; i <= n; i++) l[i]!];
      cut.remove(id);
    }
    return PackFiles._(parts, files, cut, list);
  }

  Future<Uint8List?> head(String name) async {
    for (final (_, z, _) in parts) {
      for (final e in z.entries) {
        if (e.name == name) return z.read(e);
      }
    }
    return null;
  }

  /// The locked bytes of file [id] into [out].
  Future<void> take(String id, File out) => copyPieces(files[id]!, out);

  static Future<void> copyPieces(
    List<(PageZip, ZipEntry)> from,
    File out,
  ) async {
    final f = await out.open(mode: FileMode.write);
    try {
      for (final (z, e) in from) {
        await for (final b in z.plain(e)) {
          await f.writeFrom(b);
        }
      }
    } finally {
      await f.close();
    }
  }

  /// How many pieces file [id] was cut into.
  int cutInto(String id) {
    for (final MapEntry(:key, value: (n, _, _))
        in (mark?.cuts ?? const <String, (int, int, int)>{}).entries) {
      if (_idOf(key) == id) return n;
    }
    return 1;
  }
}

/// A pack opened with its password, to be dealt out.
class PackInside {
  final File file;
  final PageZip zip;
  final Cipher cipher;
  final String title;
  final List<PartItem> items;

  /// The attachment an item stands for.
  final Map<int, Attachment> attachment;

  /// The notes and the description: what every part carries.
  final int head;
  final int notes;
  PackInside._(
    this.file,
    this.zip,
    this.cipher,
    this.title,
    this.items,
    this.attachment,
    this.head,
    this.notes,
  );

  /// Null when it is no pack; [WrongPasswordException] when [password] is
  /// not its.
  static Future<PackInside?> open(File f, String password) async {
    final PageZip z;
    try {
      z = await PageZip.open(FileSource(f));
    } catch (_) {
      return null;
    }
    ZipEntry? entry(String n) {
      for (final e in z.entries) {
        if (e.name == n) return e;
      }
      return null;
    }

    final about = entry('pack.json'), body = entry('nodes.bin');
    if (about == null || body == null) return null;
    final m = jsonDecode(utf8.decode(await z.read(about))) as Map;
    final cipher = await Cipher.fromBytes(
      await Cipher.deriveKey(
        password,
        base64Decode('${m['salt']}'),
        (m['iterations'] as num).toInt(),
      ),
    );
    final j = jsonDecode(await cipher.decryptString(await z.read(body))) as Map;
    final same = (j['same'] as Map?) ?? const {};
    final names = <String, (Attachment, String)>{};
    var notes = 0;
    for (final n in j['nodes'] as List) {
      final node = Node.fromJson((n as Map).cast<String, dynamic>());
      if (!node.isFolder) notes++;
      for (final a in node.attachments) {
        names['${same[a.id] ?? a.id}'] ??= (a, node.displayTitle);
      }
    }
    final items = <PartItem>[];
    final atts = <int, Attachment>{};
    for (final (i, e) in z.entries.indexed) {
      if (!e.name.startsWith('files/') || e.isDir) continue;
      final (a, note) = names[_idOf(e.name)] ?? (null, '');
      if (a != null) atts[i] = a;
      items.add(
        PartItem(
          i,
          a?.name ?? p.posix.basename(e.name),
          a == null ? PartKind.files : PartKind.of(a.kind),
          e.packed,
          group: note,
        ),
      );
    }
    return PackInside._(
      f,
      z,
      cipher,
      '${m['title'] ?? ''}',
      items,
      atts,
      // The list of the files, by their long ids, goes along.
      about.packed + body.packed + items.length * 60 + 4096,
      notes,
    );
  }

  /// A file unlocked in memory, for its little picture.
  Future<Uint8List> bytes(PartItem i) async {
    final e = zip.entries[i.at];
    final b = await zip.read(e);
    var at = 0;
    final out = BytesBuilder(copy: false);
    await for (final c in cipher.decryptChunks((n) async {
      final to = at + n < b.length ? at + n : b.length;
      final r = Uint8List.sublistView(b, at, to);
      at = to;
      return r;
    }, b.length)) {
      out.add(c);
    }
    return out.takeBytes();
  }

  List<PartMark> marks(List<PartPlan> plan, String name) => marksFor(
    plan,
    kind: 'pack',
    name: name,
    seed: Object.hashAll([for (final e in zip.entries.take(64)) e.crc])
        .toUnsigned(32),
    crcOf: (i) => zip.entries[i.at].crc,
    nameOf: (i) => zip.entries[i.at].name,
  );

  /// Writes part [no] of [plan] (from 1) to [out].
  Future<File> make(
    List<PartPlan> plan,
    PartMark mark,
    File out, {
    void Function(int bytes)? onBytes,
    bool Function()? stopped,
  }) async {
    final list = File('${out.path}.list');
    final b = utf8.encode(
      jsonEncode([
        for (final p in plan)
          [for (final s in p.slices) _idOf(zip.entries[s.item.at].name)],
      ]),
    );
    await list.writeAsBytes(b);
    try {
      return await writeZip(
        out,
        [
          for (final e in zip.entries)
            if (_heads.contains(e.name)) ZipPut.same(file.path, e),
          ZipPut(ZipEntry(packList, 0, b.length, b.length, 0, false), [
            PutFrom(list.path),
          ]),
          ...putsOf(plan[mark.no - 1], file.path, zip.entries),
        ],
        comment: mark.write(),
        onBytes: onBytes,
        stopped: stopped,
      );
    } finally {
      if (await list.exists()) await list.delete();
    }
  }
}

/// Parts of a pack put together into the one it was.
Future<File> joinPack(
  PartSet set,
  File out, {
  void Function(int bytes)? onBytes,
  bool Function()? stopped,
}) => set.join(
  out,
  once: _heads,
  drop: const {packList},
  onBytes: onBytes,
  stopped: stopped,
);

/// A pack loaded in part: which files are still to come and where they go.
/// `<vault>/pack_waiting/<key>/` holds `waiting.json` (random ids only) and
/// the pieces of files cut between parts, locked as they came.
class PackWaiting {
  final Directory dir;
  final String root;
  final int of;
  final Set<int> got;

  /// The names of the parts: «Видео 1».
  final List<String> labels;

  /// Id in the pack → id here.
  final Map<String, String> files;

  /// Part number → how many files are waited for from it.
  final Map<int, int> from;
  PackWaiting._(
    this.dir,
    this.root,
    this.of,
    this.got,
    this.labels,
    this.files,
    this.from,
  );

  static Directory _home(Vault v) =>
      Directory(p.join(v.store.root.path, 'pack_waiting'));

  static Directory _dirOf(Vault v, Map<String, dynamic> meta) => Directory(
    p.join(
      _home(v).path,
      '${meta['salt']}'.replaceAll(RegExp('[^A-Za-z0-9]'), '_'),
    ),
  );

  static Future<PackWaiting?> _read(Directory d) async {
    try {
      final j = jsonDecode(
        await File(p.join(d.path, 'waiting.json')).readAsString(),
      ) as Map;
      return PackWaiting._(
        d,
        j['root'] as String,
        j['of'] as int,
        {for (final x in j['got'] as List) x as int},
        [for (final x in j['labels'] as List) '$x'],
        (j['files'] as Map).cast<String, String>(),
        {
          for (final e in (j['from'] as Map).entries)
            int.parse('${e.key}'): e.value as int,
        },
      );
    } catch (_) {
      return null;
    }
  }

  /// What waits for the pack of [meta]; null when nothing does, or its
  /// folder is gone (then it is loaded anew).
  static Future<PackWaiting?> find(Vault v, Map<String, dynamic> meta) async {
    final w = await _read(_dirOf(v, meta));
    if (w == null) return null;
    final n = v.get(w.root);
    if (n != null && !n.isTrashed) return w;
    await w.drop();
    return null;
  }

  static Future<List<PackWaiting>> all(Vault v) async {
    final home = _home(v);
    if (!await home.exists()) return const [];
    return [
      await for (final d in home.list())
        if (d is Directory) ?await _read(d),
    ];
  }

  Future<void> _write() async {
    await dir.create(recursive: true);
    final f = File(p.join(dir.path, 'waiting.json'));
    final half = File('${f.path}.half');
    await half.writeAsString(
      jsonEncode({
        'root': root,
        'of': of,
        'got': got.toList(),
        'labels': labels,
        'files': files,
        'from': {for (final e in from.entries) '${e.key}': e.value},
      }),
      flush: true,
    );
    await half.rename(f.path);
  }

  Future<void> drop() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  File _piece(String id, int no) => File(p.join(dir.path, '$id.$no'));

  /// After a loading of [pack]: remembers [files] (id there → id here) that
  /// were not in it.
  static Future<void> begin(
    Vault v,
    Map<String, dynamic> meta,
    PackFiles pack,
    String root,
    Map<String, String> files,
  ) async {
    final m = pack.mark;
    final w = PackWaiting._(
      _dirOf(v, meta),
      root,
      m?.of ?? 1,
      pack.have,
      m?.labels ?? const [],
      files,
      {},
    );
    await w.drop();
    if (m == null || files.isEmpty) return;
    await w._keepPieces(pack);
    w._count(pack);
    await w._write();
  }

  void _count(PackFiles pack) {
    from.clear();
    for (final MapEntry(key: i, value: ids) in pack.list.entries) {
      if (got.contains(i)) continue;
      final n = ids.where(files.containsKey).length;
      if (n > 0) from[i] = n;
    }
  }

  Future<void> _keepPieces(PackFiles pack) async {
    for (final MapEntry(key: id, value: l) in pack.pieces.entries) {
      if (!files.containsKey(id)) continue;
      await dir.create(recursive: true);
      for (final MapEntry(key: no, value: x) in l.entries) {
        final f = _piece(id, no);
        if (await f.exists() && await f.length() == x.$2.size) continue;
        final half = File('${f.path}.half');
        await PackFiles.copyPieces([x], half);
        await half.rename(f.path);
      }
    }
  }

  /// Takes in what [pack] brings of the files waited for: how many came.
  Future<int> fill(
    Vault v,
    PackFiles pack,
    Cipher cipher,
    Directory temp, {
    void Function(int done, int all)? progress,
    bool Function()? stopped,
    Future<void> Function(Attachment a, File plain)? onFile,
  }) async {
    final used = v.usedFiles();
    // Deleted by the user meanwhile: not waited for.
    files.removeWhere((_, id) => !used.contains(id));
    await _keepPieces(pack);
    final atts = {
      for (final n in v.all)
        for (final a in n.attachments) a.id: a,
    };
    final jobs = <String, bool>{
      for (final old in files.keys)
        if (pack.files.containsKey(old))
          old: true
        else if (pack.pieces.containsKey(old) && _whole(old, pack.cutInto(old)))
          old: false,
    };
    var done = 0;
    final enc = File(p.join(temp.path, 'part_file.tmp'));
    final plain = File(p.join(temp.path, 'part_plain.tmp'));
    for (final MapEntry(key: old, value: ready) in jobs.entries) {
      if (stopped?.call() ?? false) break;
      progress?.call(done, jobs.length);
      final id = files[old]!;
      final n = pack.cutInto(old);
      try {
        if (ready) {
          await pack.take(old, enc);
        } else {
          final out = await enc.open(mode: FileMode.write);
          try {
            for (var i = 1; i <= n; i++) {
              final f = _piece(old, i);
              await for (final b in FileSource(f).pieces(0, await f.length())) {
                await out.writeFrom(b);
              }
            }
          } finally {
            await out.close();
          }
        }
        await cipher.decryptFile(enc, plain);
        if (atts[id] case final a? when onFile != null) {
          try {
            await onFile(a, plain);
          } catch (_) {}
        }
        await v.storePlainAttachment(plain, id);
      } finally {
        if (await enc.exists()) await enc.delete();
        if (await plain.exists()) await plain.delete();
      }
      files.remove(old);
      done++;
      for (var i = 1; i <= n && n > 1; i++) {
        final f = _piece(old, i);
        if (await f.exists()) await f.delete();
      }
      // Cut off here, the next try goes on with the rest.
      if (done % 20 == 0) await _write();
    }
    if (stopped?.call() ?? false) {
      await _write();
      return done;
    }
    got.addAll(pack.have);
    _count(pack);
    // A pack in one file has all there is.
    if (files.isEmpty || pack.mark == null || got.length >= of) {
      await drop();
    } else {
      await _write();
    }
    return done;
  }

  bool _whole(String id, int n) =>
      [for (var i = 1; i <= n; i++) _piece(id, i)].every((f) => f.existsSync());
}
