import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'services/platform_services.dart';
import 'ui/app_scope.dart';
import 'ui/navigation.dart';
import 'ui/screens/folder_screen.dart';
import 'ui/screens/lock_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // cryptography_flutter registers itself: native AES/PBKDF2 on Android.
  await initializeDateFormatting('ru');
  final app = AppState(RealPlatformServices());
  WidgetsBinding.instance.addObserver(app);
  await app.init();
  runApp(NottyApp(app: app));
}

class NottyApp extends StatefulWidget {
  final AppState app;
  const NottyApp({super.key, required this.app});

  @override
  State<NottyApp> createState() => _NottyAppState();
}

class _NottyAppState extends State<NottyApp> {
  // Recreated per session (see the MaterialApp key below): a reused
  // GlobalKey would carry the old navigator, with its routes, over.
  var _navigator = GlobalKey<NavigatorState>();
  var _messenger = GlobalKey<ScaffoldMessengerState>();
  bool? _session;

  @override
  void initState() {
    super.initState();
    widget.app.onLock = () {
      _navigator.currentState?.popUntil((r) => r.isFirst);
      _messenger.currentState?.clearSnackBars();
    };
    widget.app.onOpenRequest = _openById;
  }

  /// Opens the note of a tapped reminder.
  void _openById(String id) {
    final ctx = _navigator.currentContext;
    final app = widget.app;
    if (ctx == null || !app.isUnlocked) return;
    final n = app.vault.get(id);
    if (n == null || app.vault.isHidden(n)) return;
    openNode(ctx, n);
  }

  void _openPending() {
    final app = widget.app;
    final id = app.pendingOpenId;
    if (id == null || !app.isUnlocked) return;
    app.pendingOpenId = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _openById(id));
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      app: widget.app,
      child: ListenableBuilder(
        listenable: widget.app,
        builder: (context, _) {
          final app = widget.app;
          if (_session != app.isUnlocked) {
            _session = app.isUnlocked;
            _navigator = GlobalKey<NavigatorState>();
            _messenger = GlobalKey<ScaffoldMessengerState>();
          }
          _openPending();
          return MaterialApp(
            // A new navigator per session: nothing opened while unlocked can
            // survive (or even rebuild) after locking.
            key: ValueKey(app.isUnlocked),
            title: 'Notty',
            debugShowCheckedModeBanner: false,
            navigatorKey: _navigator,
            scaffoldMessengerKey: _messenger,
            theme: buildTheme(
              app.isUnlocked
                  ? Color(app.vault.settings.accent)
                  : NColors.yellow,
            ),
            locale: const Locale('ru'),
            supportedLocales: const [Locale('ru'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: switch (app.status) {
              LockStatus.loading => const Scaffold(),
              LockStatus.needsSetup || LockStatus.locked => LockScreen(
                key: ValueKey(app.status),
                app: app,
              ),
              LockStatus.unlocked => const FolderScreen(),
            },
          );
        },
      ),
    );
  }
}
