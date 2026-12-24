import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/spoilers.dart';
import '../app_scope.dart';
import '../theme.dart';

/// A card of something past the episode reached: blurred, «Спойлер ·
/// серия N»; a tap shows it (until the app is closed).
class SpoilerVeil extends StatefulWidget {
  final Node node;
  final Widget child;
  const SpoilerVeil({super.key, required this.node, required this.child});

  /// Shown on purpose while the app runs.
  static final revealed = <String>{};

  @override
  State<SpoilerVeil> createState() => _SpoilerVeilState();
}

class _SpoilerVeilState extends State<SpoilerVeil> {
  @override
  Widget build(BuildContext context) {
    final ep = SpoilerVeil.revealed.contains(widget.node.id)
        ? null
        : spoilerEpisode(context.vault, widget.node);
    if (ep == null) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        IgnorePointer(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
            child: widget.child,
          ),
        ),
        Positioned.fill(
          child: Material(
            color: Colors.black.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(6),
            child: InkWell(
              key: Key('spoiler_${widget.node.id}'),
              borderRadius: BorderRadius.circular(6),
              onTap: () =>
                  setState(() => SpoilerVeil.revealed.add(widget.node.id)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.visibility_off, color: NColors.textDim),
                    Text(
                      'Спойлер · серия $ep',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
