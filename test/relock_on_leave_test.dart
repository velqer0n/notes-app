import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('папка закрывается при выходе по relockFolder', () async {
    final (store, v) = await newVault();
    final f = await v.createNode(NodeType.folder, null, title: 'Личное');
    final sub = await v.createNode(NodeType.folder, f.id, title: 'Внутри');
    await v.setFolderPassword(f.id, '1234');
    await v.setFolderPassword(sub.id, '1234');
    v.relockFolders();
    expect(v.needsUnlock(f), isTrue);
    expect(await v.unlockFolder(f.id, '1234'), isTrue);
    await v.unlockFolder(sub.id, '1234');
    expect(v.needsUnlock(f), isFalse);
    expect(v.needsUnlock(sub), isFalse);
    // Leaving the folder re-locks it and its locked subfolder.
    v.relockFolder(f.id);
    expect(v.needsUnlock(f), isTrue);
    expect(v.needsUnlock(sub), isTrue);
    store.toString();
  });
  test(
    'настройка relockOnLeave по умолчанию включена и переключается',
    () async {
      final (_, v) = await newVault();
      expect(v.settings.relockOnLeave, isTrue);
      await v.saveSettings(v.settings.copyWith(relockOnLeave: false));
      expect(v.settings.relockOnLeave, isFalse);
      final re = await reopen(v.store);
      expect(re.settings.relockOnLeave, isFalse);
    },
  );
}
