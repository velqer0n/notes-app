// The names of the files each note of an earlier pack had: the next pack
// carries them, so what the user threw out does not come back cut anew.
//   OLD_PACK=… flutter test tool/bleach_names_test.dart
// Output: tool/lore/bleach/base_files.json {lid: [names]}.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';

void main() {
  test('names of the files in the earlier pack', () async {
    final input = InputFileStream(Platform.environment['OLD_PACK']!);
    final zip = ZipDecoder().decodeStream(input);
    List<int> entry(String name) =>
        zip.files.firstWhere((f) => f.name == name).readBytes()!;
    final m = jsonDecode(utf8.decode(entry('pack.json'))) as Map;
    final cipher = await Cipher.fromBytes(
      await Cipher.deriveKey(
        Platform.environment['OLD_PASSWORD'] ?? '1',
        base64Decode('${m['salt']}'),
        (m['iterations'] as num).toInt(),
      ),
    );
    final body = jsonDecode(
      await cipher.decryptString(Uint8List.fromList(entry('nodes.bin'))),
    ) as Map;
    await input.close();
    final out = {
      for (final n in (body['nodes'] as List).whereType<Map>())
        if (n['data'] case {'lid': final String lid})
          if (n['attachments'] case final List l when l.isNotEmpty)
            lid: [for (final a in l.whereType<Map>()) '${a['name']}'],
    };
    File(
      'tool/lore/bleach/base_files.json',
    ).writeAsStringSync('${const JsonEncoder.withIndent(' ').convert(out)}\n');
    // ignore: avoid_print
    print('${out.length} notes, ${out.values.expand((x) => x).length} files');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
