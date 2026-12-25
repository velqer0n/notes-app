import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'vault.dart';

/// How far a big pack has come in. Files already taken are kept when the
/// loading is cut off (the app closed, no space, «Стоп»), and the same pack
/// loaded again goes on from there.
///
/// One journal per pack in `<vault>/pack_resume/<key>.log`. The first line
/// says what it is; then `+old new` before a file is written and `=old new`
/// once it is whole. Only random ids are written, no titles.
class PackResume {
  final File file;

  /// Whole files: id in the pack → id here.
  final done = <String, String>{};

  /// Everything ever begun here, whole or not.
  final begun = <String>{};
  int bytes = 0;
  PackResume._(this.file);

  static const keep = Duration(days: 7);

  static Directory _dir(Vault v) =>
      Directory(p.join(v.store.root.path, 'pack_resume'));

  /// The salt is drawn anew for every pack, so it names it.
  static File _fileOf(Vault v, Map<String, dynamic> meta) {
    final key = '${meta['salt']}'.replaceAll(RegExp('[^A-Za-z0-9]'), '_');
    return File(p.join(_dir(v).path, '$key.log'));
  }

  static Future<PackResume> of(Vault v, Map<String, dynamic> meta) =>
      _read(v, _fileOf(v, meta));

  static Future<PackResume> _read(Vault v, File f) async {
    final r = PackResume._(f);
    if (!await f.exists()) return r;
    // A line cut off by a crash is only half there: skipped.
    final text = utf8.decode(await f.readAsBytes(), allowMalformed: true);
    final lines = text.split('\n')..removeLast();
    for (final l in lines) {
      final parts = l.length < 2 ? const <String>[] : l.substring(1).split(' ');
      if (parts.length != 2) continue;
      final (old, id) = (parts[0], parts[1]);
      if (l[0] == '+') r.begun.add(id);
      if (l[0] != '=') continue;
      r.begun.add(id);
      final blob = v.store.attachmentFile(id);
      if (!await blob.exists()) continue;
      r.done[old] = id;
      r.bytes += await blob.length();
    }
    return r;
  }

  Future<void> _line(String s) async {
    await file.parent.create(recursive: true);
    // After a cut-off line the next one starts anew.
    if (!_opened && await file.exists()) s = '\n$s';
    _opened = true;
    await file.writeAsString('$s\n', mode: FileMode.append, flush: true);
  }

  bool _opened = false;

  Future<void> begin(String old, String id) async {
    await _line('+$old $id');
    begun.add(id);
  }

  Future<void> took(String old, String id) async {
    await _line('=$old $id');
    done[old] = id;
  }

  /// All is in: only the journal goes.
  Future<void> close() async {
    if (await file.exists()) await file.delete();
  }

  /// Gives up: what no note shows goes too.
  Future<void> drop(Vault v) async {
    for (final id in begun.difference(v.usedFiles())) {
      await v.store.deleteAttachment(id);
    }
    await close();
  }

  /// Loadings left half-way; ones older than [keep] go at once.
  static Future<List<PackResume>> all(Vault v, {DateTime? now}) async {
    final dir = _dir(v);
    if (!await dir.exists()) return const [];
    final out = <PackResume>[];
    for (final f in await dir.list().toList()) {
      if (f is! File || !f.path.endsWith('.log')) continue;
      if (running.contains(f.path)) continue;
      final r = await _read(v, f);
      final age = (now ?? DateTime.now()).difference(await f.lastModified());
      if (age > keep) {
        await r.drop(v);
      } else {
        out.add(r);
      }
    }
    return out;
  }

  /// Journals being written now: not to be cleared under the loading.
  static final running = <String>{};
}
