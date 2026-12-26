import 'package:material_ui/material_ui.dart';

/// [ListenableBuilder] that sleeps while its screen is covered by another
/// one: every save used to build all the screens under the open one anew.
/// It is built again as soon as the screen is seen.
class QuietBuilder extends StatefulWidget {
  final Listenable listenable;
  final TransitionBuilder builder;
  final Widget? child;
  const QuietBuilder({
    super.key,
    required this.listenable,
    required this.builder,
    this.child,
  });

  @override
  State<QuietBuilder> createState() => _QuietBuilderState();
}

class _QuietBuilderState extends State<QuietBuilder> {
  bool _seen = true;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(QuietBuilder old) {
    super.didUpdateWidget(old);
    if (old.listenable == widget.listenable) return;
    old.listenable.removeListener(_changed);
    widget.listenable.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Off for what lies under a whole screen; on again, it builds itself.
    _seen = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (_seen && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.child);
}

/// Built anew only when [pick] gives something else: a row of a list does
/// not follow every tick of the player.
class PartBuilder<T> extends StatefulWidget {
  final Listenable listenable;
  final T Function() pick;
  final WidgetBuilder builder;
  const PartBuilder({
    super.key,
    required this.listenable,
    required this.pick,
    required this.builder,
  });

  @override
  State<PartBuilder<T>> createState() => _PartBuilderState<T>();
}

class _PartBuilderState<T> extends State<PartBuilder<T>> {
  late T _was = widget.pick();

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(PartBuilder<T> old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
    _was = widget.pick();
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final now = widget.pick();
    if (now == _was) return;
    setState(() => _was = now);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
