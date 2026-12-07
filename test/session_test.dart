import 'package:flutter_test/flutter_test.dart';
import 'package:notty/app_state.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('auto-lock "Никогда" opens without a password after a restart; '
      'locking by hand asks again', () async {
    final root = await tempDir();
    final services = FakeServices(root);
    AppState start() => AppState(
      services,
      iterations: testIterations,
      autoBackupAllowed: false,
    );

    final a = start();
    await a.init(root: root);
    await a.setup('master');
    expect(services.sessionKey, isNull); // default: 1 minute
    await a.updateSettings(a.vault.settings.copyWith(autoLockSeconds: -1));
    expect(services.sessionKey, isNotNull);

    // Android closed the app: a fresh start opens the vault by itself.
    final b = start();
    await b.init(root: root);
    expect(b.isUnlocked, isTrue);

    // "Заблокировать" in the menu: the next start asks for the password.
    await b.lock();
    expect(services.sessionKey, isNull);
    final c = start();
    await c.init(root: root);
    expect(c.status, LockStatus.locked);
    await c.unlock('master');
    expect(services.sessionKey, isNotNull); // still "Никогда"

    // Any other auto-lock value forgets the key.
    await c.updateSettings(c.vault.settings.copyWith(autoLockSeconds: 300));
    expect(services.sessionKey, isNull);
    final d = start();
    await d.init(root: root);
    expect(d.isUnlocked, isFalse);
  });
}
