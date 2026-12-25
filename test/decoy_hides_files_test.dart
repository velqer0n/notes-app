import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'helpers.dart';

import 'package:notty/app_state.dart';

void main() {
  test('ложный блокнот не показывает копии настоящего', () async {
    final root = await tempDir();
    final app = AppState(
      FakeServices(root),
      iterations: testIterations,
      autoBackupAllowed: false,
    );
    await app.init(root: root);
    await app.setup('master');
    // A real auto-backup on disk.
    final backups = await app.services.backupDir();
    File('${backups.path}/notty-auto-2026-01-01_00-00.zip')
        .writeAsBytesSync([1, 2, 3]);
    expect(
      (await app.autoBackups()).isNotEmpty,
      isTrue,
      reason: 'в настоящем копии видны',
    );
    await app.setDecoy('23');
    await app.lock();
    await app.unlock('23');
    expect(app.isDecoy, isTrue, reason: 'вошли в ложный блокнот');
    expect(
      await app.autoBackups(),
      isEmpty,
      reason: 'копии настоящего скрыты в ложном',
    );
    await app.lock();
  });
}
