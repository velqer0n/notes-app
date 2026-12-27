import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show askKeep;

/// Around a dialog or a screen with fields: back, or a tap beside it, asks
/// before what was entered is lost. Its own buttons close it as ever.
class KeepTyped extends StatefulWidget {
  /// All that is entered now, as one text: compared with the start.
  final String Function() entered;

  /// «СОХРАНИТЬ»: as the button of the dialog does.
  final VoidCallback onSave;

  /// The typed texts alone: when the app locks over them, they are given
  /// back after the password.
  final List<String> Function()? texts;
  final Widget child;
  const KeepTyped({
    super.key,
    required this.entered,
    required this.onSave,
    this.texts,
    required this.child,
  });

  @override
  State<KeepTyped> createState() => _KeepTypedState();
}

class _KeepTypedState extends State<KeepTyped> {
  late final String _was;
  late final List<String> _had;
  AppState? _app;

  @override
  void initState() {
    super.initState();
    _was = widget.entered();
    _had = widget.texts?.call() ?? const [];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.getInheritedWidgetOfExactType<AppScope>()?.app;
    if (app == null || app == _app) return;
    _app?.beforeLock.remove(_locking);
    _app = app..beforeLock.add(_locking);
  }

  @override
  void dispose() {
    _app?.beforeLock.remove(_locking);
    super.dispose();
  }

  void _locking() {
    if (widget.entered() == _was) return;
    final now = widget.texts?.call() ?? const [];
    _app?.leaveUnsaved([
      for (final t in now)
        if (t.trim().isNotEmpty && !_had.contains(t)) t.trim(),
    ]);
  }

  Future<void> _leave() async {
    if (widget.entered() == _was) return Navigator.pop(context);
    final keep = await askKeep(context);
    if (keep == null || !mounted) return;
    keep ? widget.onSave() : Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (did, _) {
      if (!did) unawaited(_leave());
    },
    child: widget.child,
  );
}
