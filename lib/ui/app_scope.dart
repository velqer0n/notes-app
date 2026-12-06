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
