/// Archives looked into: zip here or by the phone, rar, 7z, tar and others
/// by the phone alone.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../services/platform_services.dart';
import 'page_zip.dart';
import 'phone_folder.dart' show Unboxer;

class BoxException implements Exception {
  final String message;

  /// A password may help.
  final bool locked;
  const BoxException(this.message, {this.locked = false});
  @override
  String toString() => message;
}

const zipTypes = {'.zip', '.cbz'};

/// Only the phone reads these.
const foreignTypes = {
  '.rar', '.cbr', '.7z', '.cb7', '.tar', '.gz', '.tgz', '.bz2', '.xz', //
};

/// Comics by their names.
const comicTypes = {'.cbz', '.cbr', '.cb7'};

bool looksLikeBox(String name) {
  final e = p.extension(name).toLowerCase();
  return zipTypes.contains(e) || foreignTypes.contains(e);
}

/// One file of an archive; [at] = its number there.
class BoxEntry {
  final int at;
  final String name;
  final int size;
  final bool dir;
  final bool locked;
  const BoxEntry(
    this.at,
    this.name,
    this.size, {
    this.dir = false,
    this.locked = false,
  });
}

/// A name as the archive keeps it: old Russian zips keep it in the letters
/// of DOS or of Windows, and say nothing of it.
String boxName(Uint8List raw) {
  try {
    return utf8.decode(raw);
  } on FormatException {
    var dos = 0, win = 0;
    for (final c in raw) {
      if (c >= 0x80 && c < 0xB0) dos++;
      if (c >= 0xC0 && c < 0xE0 || c >= 0xF2) win++;
    }
    return String.fromCharCodes([
      for (final c in raw)
        if (c < 0x80)
          c
        else if (win > dos)
          c >= 0xC0
              ? 0x410 + c - 0xC0
              : const {0xA8: 0x401, 0xB8: 0x451, 0xB9: 0x2116}[c] ?? 0x5F
        else if (c < 0xB0)
          0x410 + c - 0x80
        else if (c >= 0xE0 && c < 0xF0)
          0x440 + c - 0xE0
        else
          const {0xF0: 0x401, 0xF1: 0x451, 0xFC: 0x2116}[c] ?? 0x5F,
    ]);
  }
}

class Box {
  final PlatformServices _services;
  final File file;
  final List<BoxEntry> entries;
  final PageZip? _zip;
  String password;
  Box._(this._services, this.file, this.entries, this._zip, this.password);

  /// The files inside, folders and the litter of other systems left out.
  List<BoxEntry> get files => [
    for (final e in entries)
      if (!e.dir &&
          !e.name.startsWith('__MACOSX/') &&
          p.posix.basename(e.name) != '.DS_Store')
        e,
  ];

  bool get locked => entries.any((e) => e.locked);

  static Future<Box> open(
    PlatformServices s,
    File f, {
    String password = '',
  }) async {
    final list = await s.boxList(f.path, password);
    if (list != null) return Box._(s, f, list, null, password);
    // Not the phone: a plain zip is read here.
    final PageZip z;
    try {
      z = await PageZip.open(FileSource(f));
    } catch (_) {
      throw const BoxException('Архив не читается');
    }
    return Box._(
      s,
      f,
      [
        for (final (i, e) in z.entries.indexed)
          BoxEntry(
            i,
            e.name,
            e.size,
            dir: e.name.endsWith('/'),
            locked: e.locked,
          ),
      ],
      z,
      password,
    );
  }

  /// Takes [which] out into [to]. Their names never become paths: an archive
  /// may call a file «../../something».
  Future<Map<BoxEntry, File>> take(
    Iterable<BoxEntry> which,
    Directory to,
  ) async {
    await to.create(recursive: true);
    final l = which.toList();
    final out = {for (final e in l) e: File(p.join(to.path, '${e.at}'))};
    final z = _zip;
    if (z == null) {
      await _services.boxTake(file.path, password, to.path, [
        for (final e in l) e.at,
      ]);
    } else {
      for (final MapEntry(:key, :value) in out.entries) {
        if (key.locked) {
          throw const BoxException('Архив под паролем', locked: true);
        }
        await z.copyTo(z.entries[key.at], value);
      }
    }
    for (final f in out.values) {
      if (!await f.exists()) {
        throw const BoxException('Архив повреждён: достались не все файлы');
      }
    }
    return out;
  }

  /// The same files as a plain zip at [out], for the reader of comics.
  Future<void> toZip(File out, Directory temp) async {
    final d = await temp.createTemp('box_');
    try {
      final got = await take(files, d);
      final z = await ZipOut.create(out);
      var whole = false;
      try {
        for (final MapEntry(:key, :value) in got.entries) {
          await z.addFile(key.name, value);
          await value.delete();
        }
        whole = true;
      } finally {
        await z.close(whole: whole);
      }
    } finally {
      await d.delete(recursive: true);
    }
  }

  /// Hardly anything but pictures.
  bool get isComic {
    final all = files;
    final pages = all.where((e) => isPageName(e.name)).length;
    return pages > 1 && pages * 2 >= all.length;
  }
}

/// For the folder of the phone: chapters in rar and 7z.
Unboxer unboxer(PlatformServices s, Directory temp) => Unboxer(
  (f) async => [
    for (final e in (await Box.open(s, f)).entries)
      if (!e.dir) ZipEntry(e.name, 0, e.size, e.size, 0, e.locked),
  ],
  (f, zip) async => (await Box.open(s, f)).toZip(zip, temp),
);
