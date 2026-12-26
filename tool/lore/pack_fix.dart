// The small pack for those who have the one before: the notes of the whole
// one, and only the files they may lack.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:notty/core/crypto.dart';
import 'package:path/path.dart' as p;

Future<Map> _body(Archive zip, String password) async {
  List<int> entry(String name) =>
      zip.files.firstWhere((f) => f.name == name).readBytes()!;
  final m = jsonDecode(utf8.decode(entry('pack.json'))) as Map;
  final cipher = await Cipher.fromBytes(
    await Cipher.deriveKey(
      password,
      base64Decode('${m['salt']}'),
      (m['iterations'] as num).toInt(),
    ),
  );
  return jsonDecode(
    await cipher.decryptString(Uint8List.fromList(entry('nodes.bin'))),
  ) as Map;
}

/// Each file in each note: (note, content, name, id of the file).
Iterable<(String, String, String, String)> _places(Map body) sync* {
  final sha = body['sha'] as Map;
  for (final n in (body['nodes'] as List).cast<Map>()) {
    final lid = '${(n['data'] as Map?)?['lid'] ?? n['title']}';
    for (final a in ((n['attachments'] as List?) ?? const []).cast<Map>()) {
      final s = sha[a['id']];
      if (s != null) yield (lid, '$s', '${a['name']}', '${a['id']}');
    }
  }
}

/// Writes [out] from the ready [whole] pack, for those who have [old]. A file
/// the old pack had in another note, or under another name, goes too: thrown
/// out of the one note it is no longer on the phone, and the other wants it.
Future<({int files, int moved})> makeFix(
  File whole,
  File old,
  File out,
  Directory temp, {
  required String password,
  String? oldPassword,
}) async {
  final oldIn = InputFileStream(old.path);
  final had = _places(
    await _body(ZipDecoder().decodeStream(oldIn), oldPassword ?? password),
  ).toList();
  await oldIn.close();
  final places = {for (final (lid, sha, name, _) in had) (lid, sha, name)};
  final contents = {for (final (_, sha, _, _) in had) sha};

  final input = InputFileStream(whole.path);
  final zip = ZipDecoder().decodeStream(input);
  final body = await _body(zip, password);
  final same = (body['same'] as Map?) ?? const {};
  // Two pictures alike in one note: on the phone only one of them is known
  // by its content, the other is asked for.
  final seen = <(String, String)>{};
  final twice = {
    for (final (lid, sha, _, _) in _places(body))
      if (!seen.add((lid, sha))) (lid, sha),
  };
  final take = <String>{};
  final moved = <String>{};
  for (final (lid, sha, name, id) in _places(body)) {
    if (places.contains((lid, sha, name)) && !twice.contains((lid, sha))) {
      continue;
    }
    final file = '${same[id] ?? id}';
    take.add(file);
    if (contents.contains(sha)) moved.add(file);
  }
  final work = await temp.createTemp('fix_');
  if (await out.exists()) await out.delete();
  final enc = ZipFileEncoder()..create(out.path, level: ZipFileEncoder.store);
  try {
    for (final f in zip.files) {
      final file = f.name.startsWith('files/');
      if (!f.isFile ||
          file && !take.contains(p.basenameWithoutExtension(f.name))) {
        continue;
      }
      var bytes = f.readBytes()!;
      if (f.name == 'pack.json') {
        bytes = utf8.encode(
          jsonEncode({
            ...jsonDecode(utf8.decode(bytes)) as Map,
            'files': take.length,
            'fix': true,
          }),
        );
      }
      final t = File(p.join(work.path, p.basename(f.name)));
      await t.writeAsBytes(bytes);
      await enc.addFile(t, f.name);
      await t.delete();
      f.clear();
    }
  } finally {
    await enc.close();
    await input.close();
    await work.delete(recursive: true);
  }
  return (files: take.length, moved: moved.length);
}
