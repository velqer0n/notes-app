import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/main.dart' as notty;
import 'package:notty/services/platform_services.dart';

// The app itself with a notebook that opens by itself: closed and opened
// again by .github/workflows/again.yml, which looks at the screen.

void _say(String s) => debugPrint('again: $s');

class _Back with WidgetsBindingObserver {
  final services = RealPlatformServices();
  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    _say('state ${state.name}');
    if (state != AppLifecycleState.resumed) return;
    // Asked for from outside: Android's installer is to open.
    final ask = File('${(await services.appDir()).path}/open_apk');
    if (!await ask.exists()) return;
    await ask.delete();
    final apk = File((await services.installedApk())!);
    _say('installer: ${await services.openFile(apk) ?? 'open'}');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _say('main');
  WidgetsBinding.instance.addObserver(_Back());
  final services = RealPlatformServices();
  final root = await services.appDir();
  if (!await Directory('${root.path}/vault').exists()) {
    final app = AppState(services, iterations: 1000, autoBackupAllowed: false);
    await app.init();
    await app.setup('1234');
    await app.updateSettings(
      app.settings.copyWith(autoLockSeconds: -1, secureMode: SecureMode.off),
    );
    _say('made');
  }
  // Asked for from outside: a start that never ends.
  final stuck = File('${root.path}/stuck');
  if (await stuck.exists()) {
    await stuck.delete();
    _say('stuck');
    await RealPlatformServices.startIs('starting');
    return;
  }
  await notty.main();
  _say('running');
  WidgetsBinding.instance.addPostFrameCallback((_) => _say('drawn'));
}
