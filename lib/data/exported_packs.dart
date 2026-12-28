import 'dart:io';

/// Folder files made by «Выгрузить в файл» are kept a day after export, so
/// one sent to the wrong chat or lost can be sent or saved again. One file
/// per folder: the newest replaces the older one. Layout:
/// `<appDir>/exports/<folder id>/<name>.notty`.
const exportKeep = Duration(days: 1);

class ExportedPack {
  final String folderId;
  final File file;
  final DateTime made;
  const ExportedPack(this.folderId, this.file, this.made);

  String get name => file.uri.pathSegments.last;
  DateTime get expires => made.add(exportKeep);
}

Directory exportsDir(Directory appDir) => Directory('${appDir.path}/exports');

/// Moves the fresh [file] of [folderId] in, in place of an older one.
Future<File> keepExport(Directory appDir, String folderId, File file) async {
  final dir = Directory('${exportsDir(appDir).path}/$folderId');
  if (await dir.exists()) await dir.delete(recursive: true);
  await dir.create(recursive: true);
  final name = file.uri.pathSegments.last;
  final dst = File('${dir.path}/$name');
  try {
    return await file.rename(dst.path);
  } on FileSystemException {
    // Another disk (temp and documents can differ): copy instead.
    final out = await file.copy(dst.path);
    await file.delete();
    return out;
  }
}

/// Kept files, newest first; those older than a day are deleted on the way.
Future<List<ExportedPack>> listExports(
  Directory appDir, {
  DateTime? now,
}) async {
  final root = exportsDir(appDir);
  if (!await root.exists()) return const [];
  final t = now ?? DateTime.now();
  final out = <ExportedPack>[];
  await for (final d in root.list()) {
    if (d is! Directory) continue;
    final id = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final files = await d.list().where((e) => e is File).cast<File>().toList();
    if (files.isEmpty) {
      await d.delete(recursive: true);
      continue;
    }
    final f = files.first;
    final made = await f.lastModified();
    if (t.difference(made) >= exportKeep) {
      await d.delete(recursive: true);
      continue;
    }
    out.add(ExportedPack(id, f, made));
  }
  out.sort((a, b) => b.made.compareTo(a.made));
  return out;
}

Future<void> purgeExports(Directory appDir, {DateTime? now}) async {
  await listExports(appDir, now: now);
  await listMade(appDir, now: now);
}

/// Parts of big files, and files joined from parts: a day as well, each
/// lot in a folder of its own.
Directory madeDir(Directory appDir) => Directory('${appDir.path}/made_parts');

Future<List<File>> listMade(Directory appDir, {DateTime? now}) async {
  final root = madeDir(appDir);
  if (!await root.exists()) return const [];
  final t = now ?? DateTime.now();
  final out = <File>[];
  for (final d in await root.list().toList()) {
    if (d is! Directory) continue;
    var left = 0;
    for (final f in await d.list().toList()) {
      if (f is! File) continue;
      if (t.difference(await f.lastModified()) >= exportKeep) {
        await f.delete();
        continue;
      }
      left++;
      // One being written now has another ending.
      if (!f.path.endsWith('.half') && !f.path.endsWith('.list')) out.add(f);
    }
    // A folder just made for work that begins is empty too.
    if (left == 0 && t.difference((await d.stat()).changed).inHours >= 1) {
      await d.delete(recursive: true);
    }
  }
  return out..sort((a, b) => a.path.compareTo(b.path));
}

/// The kept file of [folderId], if any is still fresh.
Future<ExportedPack?> exportOf(Directory appDir, String folderId) async {
  for (final p in await listExports(appDir)) {
    if (p.folderId == folderId) return p;
  }
  return null;
}
