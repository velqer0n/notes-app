// The small pack for those who have the one before (tool/lore/pack_fix.dart).
//   PACK_OUT=whole OLD_PACK=before FIX_OUT=… flutter test tool/bleach_fix_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'lore/pack_fix.dart';

void main() {
  test('the small pack out of the whole one', () async {
    final env = Platform.environment;
    final out = File(env['FIX_OUT']!);
    final r = await makeFix(
      File(env['PACK_OUT']!),
      File(env['OLD_PACK']!),
      out,
      Directory.systemTemp,
      password: '1',
      oldPassword: env['OLD_PASSWORD'],
    );
    // ignore: avoid_print
    print(
      '${out.path}: ${r.files} files (${r.moved} moved), '
      '${out.lengthSync() ~/ 1024} KB',
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}
