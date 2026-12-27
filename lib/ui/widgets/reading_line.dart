/// What both readers have: the time and the battery in a line, turning by
/// the volume buttons.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/reading_log.dart';
import '../../data/vault.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';

/// «19:06 · 89%»: with the phone's bars hidden there is no other clock.
class ClockLine extends StatefulWidget {
  final TextStyle style;
  const ClockLine({super.key, required this.style});

  @override
  State<ClockLine> createState() => _ClockLineState();
}

class _ClockLineState extends State<ClockLine> {
  Timer? _timer;
  int? _power;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _ask());
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final p = await context.services.battery();
    if (mounted) setState(() => _power = p);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = DateTime.now();
    return Text(
      '${t.hour}:${'${t.minute}'.padLeft(2, '0')}'
      '${_power == null ? '' : ' · $_power%'}',
      key: const Key('clockLine'),
      style: widget.style,
    );
  }
}

/// The volume buttons turn the pages while this reader is on top.
class TurnKeys {
  final PlatformServices _services;
  final BuildContext Function() _context;
  final void Function(bool on) _turn;
  bool _on = false;
  TurnKeys(this._services, this._context, this._turn);

  void set(bool on) {
    if (on == _on) return;
    _on = on;
    if (on) _services.onVolume = _heard;
    unawaited(_services.volumeKeys(on));
  }

  void _heard(bool up) {
    if (ModalRoute.of(_context())?.isCurrent ?? false) _turn(!up);
  }

  void dispose() {
    if (!_on) return;
    // The next reader may have taken them already.
    if (_services.onVolume == _heard) {
      _services.onVolume = null;
      unawaited(_services.volumeKeys(false));
    }
  }
}

/// Counts the time of reading: only while the pages go. Left open on the
/// table, it stops after three minutes.
class ReadClock {
  final Vault _vault;
  final Node _node;
  Timer? _timer;
  int _quiet = 0, _sum = 0;
  bool paused = false;
  static const _step = 15;

  ReadClock(this._vault, this._node) {
    _timer = Timer.periodic(const Duration(seconds: _step), (_) {
      if (paused || ++_quiet > 180 ~/ _step) return;
      _sum += _step;
      if (_sum >= 60) _keep();
    });
  }

  void touch() => _quiet = 0;

  void _keep() {
    addReading(_vault, _node, _sum);
    _sum = 0;
  }

  void dispose() {
    _timer?.cancel();
    Future.microtask(_keep);
  }
}
