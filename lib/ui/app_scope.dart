import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';

class AppScope extends InheritedWidget {
  final AppState app;
  const AppScope({super.key, required this.app, required super.child});

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.app;

  @override
  bool updateShouldNotify(AppScope old) => old.app != app;
}

extension AppContext on BuildContext {
  AppState get app => AppScope.of(this);
  Vault get vault => AppScope.of(this).vault;
  PlatformServices get services => AppScope.of(this).services;
}

/// Blocks screenshots and hides the app preview while [child] is shown,
/// when the "only secret screens" mode is on (accounts, cards…).
class SecureZone extends StatefulWidget {
  final bool active;
  final Widget child;
  const SecureZone({super.key, this.active = true, required this.child});

  @override
  State<SecureZone> createState() => _SecureZoneState();
}

class _SecureZoneState extends State<SecureZone> {
  AppState? _app;
  bool _held = false;

  void _sync() {
    final want = widget.active;
    if (want == _held || _app == null) return;
    _held = want;
    want ? _app!.holdSecure() : _app!.releaseSecure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app ??= AppScope.of(context);
    _sync();
  }

  @override
  void didUpdateWidget(SecureZone old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    if (_held) _app?.releaseSecure();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
