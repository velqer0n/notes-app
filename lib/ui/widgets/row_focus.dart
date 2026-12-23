import 'package:material_ui/material_ui.dart';

/// Focus of the rows of a list: a row just added gets the cursor even while
/// another one has it (`autofocus` never takes it from a field in use, so
/// the keyboard stayed with the old row).
class RowFocus {
  final _nodes = <Object, FocusNode>{};

  FocusNode of(Object key) => _nodes.putIfAbsent(key, FocusNode.new);

  /// Puts the cursor into row [key] once it is on the screen.
  void ask(Object key) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final f = _nodes[key];
    if (f != null && f.context != null) f.requestFocus();
  });

  void dispose() {
    for (final f in _nodes.values) {
      f.dispose();
    }
    _nodes.clear();
  }
}
