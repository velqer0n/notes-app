import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// A button on a message ("ОТМЕНИТЬ", "ОТКРЫТЬ").
class ToastAction {
  final String label;
  final VoidCallback onPressed;
  const ToastAction(this.label, this.onPressed);
}

class Toast {
  final int id;
  final String message;
  final ToastAction? action;
  final Color? color;
  final Duration duration;

  /// Of [Toasts.count]: what is counted, and how many so far.
  final String? counted;
  final int many;
  Toast(
    this.id,
    this.message,
    this.action,
    this.color,
    this.duration, {
    this.counted,
    this.many = 1,
  });
}

/// Short messages at the bottom of the screen. They stack instead of
/// waiting for each other: the newest is at the bottom, older ones move
/// up, each leaves by itself after a few seconds, and when there are more
/// than [maxShown] the oldest goes first.
class Toasts extends ChangeNotifier {
  Toasts._();
  static final instance = Toasts._();

  static const maxShown = 5;
  final List<Toast> items = [];

  /// Screens open that keep their buttons at the bottom (editors): messages
  /// go to the top meanwhile.
  int _raised = 0;
  bool get raised => _raised > 0;
  void raise(bool up) {
    _raised += up ? 1 : -1;
    // Called while screens are built or taken down.
    scheduleMicrotask(notifyListeners);
  }

  int _next = 0;

  void show(
    String message, {
    ToastAction? action,
    Color? color,
    Duration? duration,
  }) {
    items.add(
      Toast(
        _next++,
        message,
        action,
        color,
        duration ?? Duration(seconds: action == null ? 5 : 7),
      ),
    );
    while (items.length > maxShown) {
      items.removeAt(0);
    }
    notifyListeners();
  }

  /// The same thing done again and again is one message with a growing
  /// number, not a pile of them.
  void count(
    String what,
    int more,
    String Function(int all) message, {
    ToastAction? action,
  }) {
    final was = items.where((t) => t.counted == what).firstOrNull;
    final all = more + (was?.many ?? 0);
    items
      ..remove(was)
      ..add(
        Toast(
          _next++,
          message(all),
          action,
          null,
          Duration(seconds: action == null ? 3 : 4),
          counted: what,
          many: all,
        ),
      );
    while (items.length > maxShown) {
      items.removeAt(0);
    }
    notifyListeners();
  }

  void dismiss(int id) {
    final before = items.length;
    items.removeWhere((t) => t.id == id);
    if (items.length != before) notifyListeners();
  }

  void clear() {
    if (items.isEmpty) return;
    items.clear();
    notifyListeners();
  }
}

/// Shows [Toasts] over [child]; put it in MaterialApp.builder.
class ToastHost extends StatelessWidget {
  final Widget child;
  const ToastHost({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Stack(
      children: [
        child,
        ListenableBuilder(
          listenable: Toasts.instance,
          builder: (context, _) => Positioned(
            left: 12,
            right: 12,
            // Above the bottom bars (attachments, navigation) and the
            // keyboard.
            bottom: Toasts.instance.raised
                ? null
                : mq.viewInsets.bottom + mq.viewPadding.bottom + 72,
            top: Toasts.instance.raised ? mq.viewPadding.top + 60 : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final t in Toasts.instance.items)
                  _ToastTile(key: ValueKey(t.id), toast: t),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ToastTile extends StatefulWidget {
  final Toast toast;
  const _ToastTile({super.key, required this.toast});

  @override
  State<_ToastTile> createState() => _ToastTileState();
}

class _ToastTileState extends State<_ToastTile>
    with SingleTickerProviderStateMixin {
  late final _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..forward();
  // Cancelled in dispose: nothing is left pending when the screen goes.
  late final Timer _timer = Timer(widget.toast.duration, _close);

  @override
  void initState() {
    super.initState();
    _timer;
  }

  void _close() => Toasts.instance.dismiss(widget.toast.id);

  @override
  void dispose() {
    _timer.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.toast;
    final bg = t.color ?? const Color(0xFFE9E3D8);
    final fg = t.color == null ? const Color(0xFF1E2228) : Colors.white;
    final action = t.action;
    return SizeTransition(
      sizeFactor: CurvedAnimation(parent: _in, curve: Curves.easeOut),
      alignment: Alignment.bottomCenter,
      child: FadeTransition(
        opacity: _in,
        child: Dismissible(
          key: ValueKey('toastSwipe_${t.id}'),
          onDismissed: (_) => _close(),
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Material(
              key: Key('toast_${t.id}'),
              color: bg,
              elevation: 0,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _close,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        action == null ? 14 : 4,
                        action == null ? 16 : 4,
                        action == null ? 14 : 4,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              t.message,
                              style: TextStyle(color: fg, fontSize: 15),
                            ),
                          ),
                          if (action != null)
                            TextButton(
                              onPressed: () {
                                _close();
                                action.onPressed();
                              },
                              child: Text(
                                action.label,
                                style: TextStyle(
                                  color: t.color == null
                                      ? const Color(0xFF8A6D00)
                                      : Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Messages sit above every screen, so a menu, sheet or dialog opening
/// under them would be partly covered: they make way for it.
class ToastsObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) Toasts.instance.clear();
  }
}
