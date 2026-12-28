/// A moment turned on wheels, as an alarm clock is set.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart';

/// Asks for a time in hundredths of a second. The wheels stand at [now] and
/// go no further than [most]; [wrong] says why a time will not do, or null.
Future<int?> askTime(
  BuildContext context, {
  required String title,
  required int now,
  required int most,
  required String? Function(int hundredths) wrong,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  // A wheel turned down is not the sheet pulled down.
  enableDrag: false,
  builder: (_) => _Pad(title: title, now: now, most: most, wrong: wrong),
);

/// Where to put the line, in samples of [rate]: on the same wheels.
Future<int?> askMoment(
  BuildContext context, {
  required int now,
  required int length,
  required int rate,
}) async {
  int h(int samples) => (samples * 100 / rate).round();
  final got = await askTime(
    context,
    title: 'Перейти ко времени',
    now: h(now),
    most: h(length),
    wrong: (x) => x > h(length) ? 'Это дальше конца' : null,
  );
  return got == null ? null : (got * rate ~/ 100).clamp(0, length);
}

class _Pad extends StatefulWidget {
  final String title;
  final int now, most;
  final String? Function(int) wrong;
  const _Pad({
    required this.title,
    required this.now,
    required this.most,
    required this.wrong,
  });

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  late int _min = widget.now ~/ 6000;
  late int _sec = widget.now ~/ 100 % 60;
  late int _part = widget.now % 100;

  int get _time => (_min * 60 + _sec) * 100 + _part;

  @override
  Widget build(BuildContext context) {
    final wrong = widget.wrong(_time);
    Widget sign(String s) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Text(s, style: const TextStyle(fontSize: 34)),
    );
    final minutes = math.max(widget.most, widget.now) ~/ 6000 + 1;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          12,
          16,
          12,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title),
            const SizedBox(height: 4),
            Text(
              'Крутите колёсики или нажмите на число, чтобы набрать',
              textAlign: TextAlign.center,
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (minutes > 1) ...[
                  _Wheel(
                    key: const Key('wheelMin'),
                    name: 'мин',
                    count: minutes,
                    value: _min,
                    pad: 1,
                    onTurn: (v) => setState(() => _min = v),
                  ),
                  sign(':'),
                ],
                _Wheel(
                  key: const Key('wheelSec'),
                  name: 'сек',
                  count: 60,
                  value: _sec,
                  onTurn: (v) => setState(() => _sec = v),
                ),
                sign('.'),
                _Wheel(
                  key: const Key('wheelPart'),
                  name: 'сотые',
                  count: 100,
                  value: _part,
                  onTurn: (v) => setState(() => _part = v),
                ),
              ],
            ),
            SizedBox(
              height: 26,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  wrong ?? '',
                  key: const Key('padWrong'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const Key('padCancel'),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('ОТМЕНА'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 50,
                    child: FilledButton(
                      key: const Key('padDone'),
                      onPressed: wrong != null
                          ? null
                          : () => Navigator.pop(context, _time),
                      child: const Text('ГОТОВО'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One wheel of numbers, round and round; a tap on the number in the middle
/// lets it be typed.
class _Wheel extends StatefulWidget {
  final String name;
  final int count, value, pad;
  final ValueChanged<int> onTurn;
  const _Wheel({
    super.key,
    required this.name,
    required this.count,
    required this.value,
    required this.onTurn,
    this.pad = 2,
  });

  @override
  State<_Wheel> createState() => _WheelState();
}

class _WheelState extends State<_Wheel> {
  static const _row = 52.0;
  late final _at = FixedExtentScrollController(initialItem: widget.value);
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _typing = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _typing) setState(() => _typing = false);
    });
  }

  @override
  void dispose() {
    _at.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String _shown(int v) => '$v'.padLeft(widget.pad, '0');

  void _type() {
    _text.value = TextEditingValue(
      text: _shown(widget.value),
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: _shown(widget.value).length,
      ),
    );
    setState(() => _typing = true);
    _focus.requestFocus();
  }

  void _typed(String s) {
    final v = int.tryParse(s);
    if (v == null || v >= widget.count) return;
    // The nearest such number of the endless wheel.
    final now = _at.selectedItem;
    _at.jumpToItem(now - now % widget.count + v);
    widget.onTurn(v);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 88,
    child: Column(
      children: [
        SizedBox(
          height: _row * 3,
          child: Stack(
            children: [
              Center(
                child: Container(
                  height: _row,
                  decoration: BoxDecoration(
                    color: context.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Opacity(
                opacity: _typing ? 0 : 1,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    final by = (d.localPosition.dy / _row).floor() - 1;
                    if (by == 0) return _type();
                    unawaited(
                      _at.animateToItem(
                        _at.selectedItem + by,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                      ),
                    );
                  },
                  child: ListWheelScrollView.useDelegate(
                    controller: _at,
                    itemExtent: _row,
                    diameterRatio: 1.6,
                    physics: const FixedExtentScrollPhysics(),
                    onSelectedItemChanged: (i) {
                      unawaited(HapticFeedback.selectionClick());
                      widget.onTurn(i % widget.count);
                    },
                    childDelegate: ListWheelChildLoopingListDelegate(
                      children: [
                        for (var i = 0; i < widget.count; i++)
                          Center(
                            child: Text(
                              _shown(i),
                              style: TextStyle(
                                fontSize: 32,
                                color: i == widget.value
                                    ? context.accent
                                    : NColors.textDim,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_typing)
                Center(
                  child: TextField(
                    key: Key('typed_${widget.name}'),
                    controller: _text,
                    focusNode: _focus,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    maxLength: math.max(2, '${widget.count - 1}'.length),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: TextStyle(fontSize: 32, color: context.accent),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      counterText: '',
                      filled: false,
                    ),
                    onChanged: _typed,
                    onSubmitted: (_) => _focus.unfocus(),
                  ),
                ),
            ],
          ),
        ),
        Text(
          widget.name,
          style: TextStyle(color: NColors.textDim, fontSize: 12),
        ),
      ],
    ),
  );
}

/// A small button that goes on while it is held, faster and faster: [go] is
/// told how many steps to take at once.
class HoldButton extends StatefulWidget {
  final IconData icon;
  final String? tooltip;
  final double size;
  final Color color;

  /// The most steps at once, after a few seconds.
  final int most;
  final void Function(int steps) go;
  const HoldButton(
    this.icon,
    this.go, {
    super.key,
    this.tooltip,
    this.size = 20,
    this.color = Colors.white70,
    this.most = 100,
  });

  /// How many steps the [tick]th beat of a held button takes.
  static int stepsAt(int tick, int most) => math.min(most, switch (tick) {
    < 8 => 1,
    < 20 => 5,
    < 35 => 20,
    _ => 100,
  });

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton> {
  Timer? _t;
  int _tick = 0;

  void _end() {
    _t?.cancel();
    _t = null;
  }

  @override
  void dispose() {
    _end();
    super.dispose();
  }

  void _start() {
    _end();
    _tick = 0;
    unawaited(HapticFeedback.selectionClick());
    _t = Timer.periodic(
      const Duration(milliseconds: 60),
      (_) => widget.go(HoldButton.stepsAt(_tick++, widget.most)),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.tooltip,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.go(1),
      onLongPressStart: (_) => _start(),
      onLongPressEnd: (_) => _end(),
      onLongPressCancel: _end,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Icon(widget.icon, color: widget.color, size: widget.size),
      ),
    ),
  );
}
