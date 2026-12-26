import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// A sheet is as high as it needs, but a strip of the screen stays above it:
/// a tap there closes it. Lies right around the screens, under the bars of
/// the player and of the work, so their height is not counted.
class SheetRoom extends StatelessWidget {
  final Widget child;
  const SheetRoom({super.key, required this.child});

  static const _strip = 56.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final t = Theme.of(context);
      final top = MediaQuery.paddingOf(context).top;
      return Theme(
        data: t.copyWith(
          bottomSheetTheme: t.bottomSheetTheme.copyWith(
            constraints: BoxConstraints(
              maxWidth: 640,
              maxHeight: max(120, box.maxHeight - top - _strip),
            ),
          ),
        ),
        child: child,
      );
    },
  );
}
