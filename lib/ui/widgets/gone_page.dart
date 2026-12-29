import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Stands in place of a screen whose note or folder is gone. It leaves by
/// itself as soon as it is the top one: now, or when what lies over it is
/// closed. Only this screen goes, not the one below. Should it stay, it says
/// what happened: never an empty window.
class GonePage extends StatefulWidget {
  /// False where the screen closes itself.
  final bool leave;
  const GonePage({super.key, this.leave = true});

  @override
  State<GonePage> createState() => _GonePageState();
}

class _GonePageState extends State<GonePage> {
  Timer? _wait;
  bool _told = false;

  @override
  void initState() {
    super.initState();
    // Not flashed at one who is leaving anyway.
    _wait = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _told = true);
    });
  }

  // Called again when the route becomes the top one.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!widget.leave || route == null || !route.isCurrent) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !route.isCurrent || route.isFirst) return;
      Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_told
      ? const Scaffold()
      : Scaffold(
          appBar: AppBar(),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Этого здесь больше нет: удалено или перемещено',
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim),
              ),
            ),
          ),
        );
}
