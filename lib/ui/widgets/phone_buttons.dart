import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Every screen ends above the phone's own buttons (back, home, recent): the
/// app is drawn under them, and the end of a list would stay behind. The thin
/// line of gestures hides nothing and keeps the screen whole.
class AbovePhoneButtons extends StatelessWidget {
  final Widget child;
  const AbovePhoneButtons({super.key, required this.child});

  /// Lower than this it is the line of gestures.
  static const _buttons = 40.0;

  /// Screens that hide and show the buttons by a tap (a page of manga) lie
  /// under them, so that nothing jumps.
  static final under = ValueNotifier(0);

  /// Called while a screen is built or taken away, when the root must not be
  /// marked to build: the change comes right after.
  static void lieUnder(bool on) =>
      scheduleMicrotask(() => under.value += on ? 1 : -1);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: under,
    builder: (context, n, _) {
      final mq = MediaQuery.of(context);
      final on = n == 0 && mq.padding.bottom >= _buttons;
      return ColoredBox(
        color: NColors.background,
        child: Padding(
          padding: EdgeInsets.only(bottom: on ? mq.padding.bottom : 0),
          child: MediaQuery(
            data: on ? mq.removePadding(removeBottom: true) : mq,
            child: child,
          ),
        ),
      );
    },
  );
}
