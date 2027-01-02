import 'dart:async';

import 'dart:io' show HttpOverrides, Platform;

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'services/net_gate.dart';
import 'app_state.dart';
import 'core/avif.dart';
import 'data/odd_pictures.dart' show drawOdd;
import 'core/crypto.dart';
import 'data/settings.dart';
import 'services/audio_handler.dart';
import 'services/background_work.dart';
import 'services/phone_crypt.dart';
import 'services/platform_services.dart';
import 'services/slow_log.dart';
import 'services/read_aloud.dart';
import 'ui/dialogs/unsaved.dart';
import 'ui/widgets/audio_player.dart';
import 'ui/widgets/drawer_swipe.dart';
import 'ui/widgets/now_playing.dart';
import 'ui/widgets/phone_buttons.dart';
import 'ui/widgets/sheet_room.dart';
import 'ui/app_scope.dart';
import 'ui/share_in.dart';
import 'ui/story/reader_screen.dart';
import 'ui/story/say_bar.dart';
import 'ui/web/web_photos_screen.dart' show KeptWeb;
import 'ui/web/web_rest.dart';
import 'ui/web/web_watch.dart' show WebWatcher;
import 'data/web_ready.dart';
import 'ui/widgets/work_bar.dart';
import 'ui/widgets/focus_observer.dart';
import 'ui/widgets/toasts.dart';
import 'ui/navigation.dart';
import 'ui/one_window.dart';
import 'ui/phone_gallery.dart';
import 'ui/screens/folder_screen.dart';
import 'ui/screens/lock_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LateTaps.instance.listen();
  if (Platform.isAndroid) {
    avifDecoder = RealPlatformServices.readAvif;
    avifSpoiled = RealPlatformServices.isSpoiledAvif;
  }
  oddDecoder = drawOdd;
  HttpOverrides.global = GatedHttp();
  NetGate.instance.onRefused = () => Toasts.instance.show(
    'Включено «Без интернета». Выключить: Настройки → Безопасность',
  );
  // Told of the first screen too: when it never comes, Android starts the
  // app anew instead of showing an empty window.
  unawaited(RealPlatformServices.startIs('starting'));
  // cryptography_flutter registers itself: native AES/PBKDF2 on Android.
  await initializeDateFormatting('ru');
  // Every download writes a line into the journal of background work.
  final services = RealPlatformServices()
    ..netLog = BackgroundWork.instance.note;
  // Files are encrypted beside the thread that draws the screen.
  Cipher.files = PhoneCrypt();
  final app = AppState(services);
  WidgetsBinding.instance.addObserver(app);
  final sw = Stopwatch()..start();
  Object? wrong;
  try {
    await app.init();
  } catch (e) {
    wrong = e;
  }
  app.entry = app.entry.copyWith(start: sw.elapsed);
  unawaited(startAudioService());
  runApp(
    wrong == null || app.status != LockStatus.loading
        ? NottyApp(app: app)
        : StartTrouble(wrong: wrong, onAgain: services.restart),
  );
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => unawaited(RealPlatformServices.startIs('drawn')),
  );
}

/// The app could not start: said in words, not with an empty screen.
class StartTrouble extends StatelessWidget {
  final Object wrong;
  final Future<void> Function() onAgain;
  const StartTrouble({super.key, required this.wrong, required this.onAgain});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildTheme(NColors.yellow),
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Text(
                  'Notty не смогла открыться',
                  style: TextStyle(fontSize: 20),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Заметки на месте. Не удаляйте приложение и не очищайте '
                  'его данные — перезапустите.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('startAgain'),
                  onPressed: onAgain,
                  child: const Text('Перезапустить'),
                ),
                const SizedBox(height: 16),
                Text(
                  '$wrong',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class NottyApp extends StatefulWidget {
  final AppState app;
  const NottyApp({super.key, required this.app});

  @override
  State<NottyApp> createState() => _NottyAppState();
}

class _NottyAppState extends State<NottyApp> with WidgetsBindingObserver {
  // Recreated per session (see the MaterialApp key below): a reused
  // GlobalKey would carry the old navigator, with its routes, over.
  var _navigator = GlobalKey<NavigatorState>();
  var _messenger = GlobalKey<ScaffoldMessengerState>();
  final _toastsObserver = ToastsObserver();
  final _oneWindow = OneWindow();
  final _focusObserver = FocusObserver();
  bool? _session;

  @override
  void initState() {
    super.initState();
    widget.app.onLock = () {
      _navigator.currentState?.popUntil((r) => r.isFirst);
      _messenger.currentState?.clearSnackBars();
      Toasts.instance.clear();
    };
    widget.app.onOpenRequest = _openById;
    if (widget.app.services case final RealPlatformServices real) {
      real.galleryPicker =
          ({
            required images,
            required videos,
            required many,
            direct = false,
            albums = false,
            onCopy,
          }) async => switch (_navigator.currentState) {
            final nav? => await pickFromPhoneGallery(
              nav,
              images: images,
              videos: videos,
              many: many,
              direct: direct,
              albums: albums,
              onCopy: onCopy,
            ),
            _ => const [],
          };
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (widget.app.settings.theme == ThemeChoice.system) setState(() {});
  }

  /// Switches [NColors] to the chosen palette. Many widgets read it
  /// directly (some are const), so on a change every element rebuilds.
  void _applyPalette(AppSettings s) {
    final light = switch (s.theme) {
      ThemeChoice.dark => false,
      ThemeChoice.light => true,
      ThemeChoice.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.light,
    };
    if (light == NColors.light) return;
    NColors.light = light;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void rebuild(Element e) {
        e.markNeedsBuild();
        e.visitChildren(rebuild);
      }

      (context as Element).visitChildren(rebuild);
    });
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

  void _giveUnsaved() {
    final text = widget.app.takeUnsaved();
    if (text.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _navigator.currentContext;
      if (c != null && c.mounted) unawaited(showUnsaved(c, text));
    });
  }

  /// The site that waits for a code, when the app was locked meanwhile.
  /// With it, or after the phone dropped the app, the list that was being
  /// ticked there. Only at the way in; [asked]: for something else.
  void _openSite({required bool first, required bool asked}) {
    if (!widget.app.isUnlocked) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _navigator.currentContext;
      if (c != null && c.mounted && widget.app.isUnlocked) {
        final ready = first ? WebReady.left(widget.app.vault) : null;
        unawaited(
          KeptWeb.back(c, ready: ready).then((kept) async {
            if (!kept && !asked && ready != null && c.mounted) {
              await resumeReady(c, ready);
            }
            if (c.mounted && widget.app.isUnlocked) await offerRest(c);
            WebWatcher.instance.start(widget.app, () => _navigator);
          }),
        );
      }
    });
  }

  void _openPending() {
    final app = widget.app;
    final id = app.pendingOpenId;
    if (id == null || !app.isUnlocked) return;
    app.pendingOpenId = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _openById(id));
  }

  /// The story read aloud, opened where it sounds.
  void _openReading() {
    final id = ReadAloud.instance.nodeId;
    final c = _navigator.currentContext;
    final n = id == null || !widget.app.isUnlocked
        ? null
        : widget.app.vault.get(id);
    if (n == null || c == null) return;
    unawaited(openReader(c, n));
  }

  /// After unlocking: back to the folder or note open last time (unless a
  /// reminder or something shared asks for another place).
  void _openPlace() {
    final app = widget.app;
    if (!app.isUnlocked) return;
    final writing = app.writing;
    app.writing = null;
    final id = app.pendingPlace;
    app.pendingPlace = null;
    if (app.pendingOpenId != null || app.pendingShare != null) return;
    if (writing != null && app.vault.get(writing.node) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _navigator.currentContext;
        if (ctx != null) restoreWriting(ctx, writing);
      });
      return;
    }
    if (id == null) return;
    if (!app.settings.reopenLast) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _navigator.currentContext;
      if (ctx != null) restorePlace(ctx, id);
    });
  }

  /// Shows "Сохранить в Notty" for something shared from another app.
  void _sharePending() {
    final app = widget.app;
    final d = app.pendingShare;
    if (d == null || !app.isUnlocked) return;
    app.pendingShare = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _navigator.currentContext;
      if (ctx == null) {
        app.pendingShare = d;
        return;
      }
      receiveShared(ctx, d);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      app: widget.app,
      child: ListenableBuilder(
        listenable: widget.app,
        builder: (context, _) {
          final app = widget.app;
          final first = _session != app.isUnlocked;
          if (first) {
            _session = app.isUnlocked;
            _navigator = GlobalKey<NavigatorState>();
            _messenger = GlobalKey<ScaffoldMessengerState>();
          }
          final asked = app.pendingOpenId != null || app.pendingShare != null;
          _openPlace();
          _openPending();
          _sharePending();
          _giveUnsaved();
          _openSite(first: first, asked: asked);
          final s = app.settings;
          _applyPalette(s);
          return MaterialApp(
            // A new navigator per session: nothing opened while unlocked can
            // survive (or even rebuild) after locking.
            key: ValueKey(app.isUnlocked),
            title: 'Notty',
            debugShowCheckedModeBanner: false,
            scrollBehavior: const NottyScrollBehavior(),
            navigatorKey: _navigator,
            navigatorObservers: [
              _toastsObserver,
              _focusObserver,
              SlowLog.instance,
              _oneWindow,
            ],
            scaffoldMessengerKey: _messenger,
            theme: buildTheme(
              app.isUnlocked
                  ? Color(app.vault.settings.accent)
                  : NColors.yellow,
            ),
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              // Horizontal lists win over the side menu's swipe.
              final body = AbovePhoneButtons(
                child: DrawerSwipeFilter(
                  child: ToastHost(
                    child: WorkBar(
                      private: !app.isUnlocked,
                      navigator: () => _navigator.currentState,
                      child: ReadingBar(
                        private: !app.isUnlocked,
                        onOpen: _openReading,
                        child: NowPlayingBar(
                          private: !app.isUnlocked,
                          onOpen: () => _navigator.currentState?.push(
                            MaterialPageRoute(
                              builder: (_) => const AudioPlayerScreen(),
                            ),
                          ),
                          child: SheetRoom(child: child!),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              if (s.textScale == 1.0) return body;
              return MediaQuery(
                data: mq.copyWith(
                  textScaler: _Scaled(mq.textScaler, s.textScale),
                ),
                child: body,
              );
            },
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

/// The phone's text size times the app's own.
class _Scaled extends TextScaler {
  final TextScaler base;
  final double factor;
  const _Scaled(this.base, this.factor);

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => base.scale(14) / 14 * factor;

  @override
  bool operator ==(Object other) =>
      other is _Scaled && other.base == base && other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
