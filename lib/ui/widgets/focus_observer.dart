import 'package:material_ui/material_ui.dart';

/// Coming back from another screen does not bring the keyboard up again.
///
/// A route remembers its last focused field and gives the focus back when
/// it is on top again: open a story's part with the cursor left in the
/// title, return, and the keyboard is there. Dialogs and sheets are left
/// alone: typing goes on after them.
class FocusObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute || previousRoute is! ModalRoute) return;
    final below = previousRoute.subtreeContext;
    if (below == null || !below.mounted) return;
    FocusScope.of(below, createDependency: false).focusedChild?.unfocus();
  }
}
