/// A file of the phone moved into the vault piece by piece, for one that has
/// no room beside its own encrypted copy. From the end of the file: a piece
/// is encrypted into its place, written out to the disk, read back, and only
/// then cut off the original. So every byte is all the time in one of the
/// two, and a move broken off anywhere is taken up again.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import 'models.dart';
import 'vault.dart';
import 'vault_store.dart';

/// What is known of a move under way; kept till the file is in its note.
class MoveRecord {
  /// Of the attachment to be.
  final String id;
  final String path, nodeId, name;
  final int size;
  final AttachmentKind kind;
  final bool gallery;
  final DateTime? madeAt;
  const MoveRecord({
    required this.id,
    required this.path,
    required this.nodeId,
    required this.name,
    required this.size,
    required this.kind,
    this.gallery = false,
    this.madeAt,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'node': nodeId,
    'name': name,
    'size': size,
    'kind': kind.name,
    if (gallery) 'gallery': true,
    'made': ?madeAt?.millisecondsSinceEpoch,
  };

  factory MoveRecord.fromJson(Map j) => MoveRecord(
    id: '${j['id']}',
    path: '${j['path']}',
    nodeId: '${j['node']}',
    name: '${j['name']}',
    size: j['size'] as int,
    kind: AttachmentKind.values.asNameMap()[j['kind']] ?? AttachmentKind.file,
    gallery: j['gallery'] == true,
    madeAt: j['made'] is int
        ? DateTime.fromMillisecondsSinceEpoch(j['made'] as int)
        : null,
  );

  /// Called so while it is being cut: no gallery shows half a video, and it
  /// is not thrown away as a broken one.
  File get cut => File('$path.notty');
}

/// The free room a move by pieces needs, whatever the size of the file.
const moveRoom = 64 << 20;

/// Only what lies on the same storage gives its room to the vault: of a
/// memory card nothing would be won.
bool sharesRoom(String path) =>
    !path.startsWith('/storage/') || path.startsWith('/storage/emulated/');

class MoveIn {
  final Vault v;
  final MoveRecord rec;
  MoveIn(this.v, this.rec);

  /// Written out and cut off in one go.
  static const _pieces = 8;

  File get _record => File(p.join(v.store.movingDir.path, '${rec.id}.bin'));
  File get _data => File(p.join(v.store.movingDir.path, '${rec.id}.data'));

  static Future<List<MoveRecord>> pending(Vault v) async {
    final dir = v.store.movingDir;
    if (!await dir.exists()) return const [];
    final out = <MoveRecord>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.bin')) continue;
      try {
        out.add(
          MoveRecord.fromJson(
            jsonDecode(await v.cipher.decryptString(await f.readAsBytes()))
                as Map,
          ),
        );
      } catch (_) {
        // Not of ours, or spoiled: left lying.
      }
    }
    return out;
  }

  /// Brings the file over; what was done before is not done again. [onPart]
  /// saying false stops it ([FileStoppedException]): [run] goes on later.
  Future<void> run({bool Function(int done, int all)? onPart}) async {
    final store = v.store, c = v.cipher;
    final target = store.attachmentFile(rec.id);
    if (await target.exists()) return;
    await store.movingDir.create(recursive: true);
    if (!await _record.exists()) {
      await writeAtomic(
        _record,
        await c.encryptString(jsonEncode(rec.toJson())),
      );
    }
    var source = rec.cut;
    if (!await source.exists()) {
      final whole = File(rec.path);
      if (!await whole.exists()) {
        throw const CorruptDataException('исходный файл пропал с телефона');
      }
      if (await whole.length() != rec.size) {
        throw const CorruptDataException('исходный файл изменился');
      }
      source = await whole.rename(source.path);
    }
    const chunk = Cipher.chunkSize;
    final count = math.max(1, (rec.size / chunk).ceil());
    // For reading and writing, what is there stays.
    final input = await source.open(mode: FileMode.append);
    RandomAccessFile? out;
    try {
      var length = await input.length();
      if (length > rec.size || (length < rec.size && length % chunk != 0)) {
        throw const CorruptDataException('исходный файл изменился');
      }
      if (length < rec.size && !await _data.exists()) {
        throw const CorruptDataException('перенесённая часть пропала');
      }
      out = await _data.open(mode: FileMode.append);
      while (length > 0) {
        if (onPart != null && !onPart(rec.size - length, rec.size)) {
          throw const FileStoppedException();
        }
        final end = (length / chunk).ceil();
        final from = math.max(0, end - _pieces);
        final plain = <Uint8List>[];
        await input.setPosition(from * chunk);
        for (var i = from; i < end; i++) {
          final b = await _full(input, math.min(chunk, length - i * chunk));
          plain.add(b);
          await out.setPosition(Cipher.chunkOffset(i));
          await out.writeFrom(await c.sealChunk(b, i, i == count - 1));
        }
        if (from == 0) {
          await out.setPosition(0);
          await out.writeFrom(Cipher.magic);
        }
        await out.flush();
        // Read back before the original goes.
        await out.setPosition(Cipher.chunkOffset(from));
        for (var i = from; i < end; i++) {
          final b = await c.openChunk(
            await _full(out, plain[i - from].length + Cipher.chunkExtra),
            i,
            i == count - 1,
          );
          if (!_same(b, plain[i - from])) {
            throw const CorruptDataException('копия не совпала');
          }
        }
        length = from * chunk;
        await input.truncate(length);
      }
    } finally {
      await input.close();
      await out?.close();
    }
    await _data.rename(target.path);
    onPart?.call(rec.size, rec.size);
  }

  /// The file stands in its note: nothing more is to be kept in mind.
  Future<void> done() async {
    // Empty by now.
    final f = rec.cut;
    if (await f.exists() && await f.length() == 0) await f.delete();
    if (await _record.exists()) await _record.delete();
  }

  static Future<Uint8List> _full(RandomAccessFile f, int n) async {
    final b = await f.read(n);
    if (b.length != n) throw const CorruptDataException('файл обрезан');
    return b;
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Empty folders that moved files left behind go too, from where the files
/// lay up to [top], but never one right in [root] (Загрузки, DCIM…).
Future<void> dropEmptied(
  Iterable<String> files,
  String top,
  String root,
) async {
  final dirs = <String>{};
  for (final f in files) {
    for (
      var d = p.posix.dirname(f);
      (d == top || p.posix.isWithin(top, d)) &&
          p.posix.isWithin(root, p.posix.dirname(d));
      d = p.posix.dirname(d)
    ) {
      dirs.add(d);
    }
  }
  for (final d in dirs.toList()..sort((a, b) => b.length - a.length)) {
    try {
      // Not empty: refused.
      await Directory(d).delete();
    } on FileSystemException {
      continue;
    }
  }
}
