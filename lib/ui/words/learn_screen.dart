import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/phrases.dart';
import '../../services/say_text.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'say.dart';

/// Cards one by one: remembered ones come back later and later, the others
/// in this very round.
class LearnScreen extends StatefulWidget {
  final String nodeId;

  /// Everything, not only what is due.
  final bool all;
  const LearnScreen({super.key, required this.nodeId, this.all = false});

  @override
  State<LearnScreen> createState() => _LearnScreenState();
}

class _LearnScreenState extends State<LearnScreen> {
  List<Phrase>? _left;
  late String _lang;
  int _count = 0, _right = 0;
  final _missed = <String>{};
  bool _open = false;

  /// One's own language first: harder, and one learns to say it.
  bool get _turned => context.vault.settings.views['learnTurned'] == true;
  bool get _aloud => context.vault.settings.views['learnAloud'] == true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_left != null) return;
    final n = context.vault.get(widget.nodeId);
    final s = n == null ? const PhraseSet([]) : PhraseSet.of(n);
    _lang = s.lang;
    final l = s.round(dayOf(DateTime.now()), all: widget.all);
    _left = widget.all ? (l..shuffle()) : l;
    _count = l.length;
    WidgetsBinding.instance.addPostFrameCallback((_) => _sayFront());
  }

  @override
  void dispose() {
    unawaited(SayText.instance.stop());
    super.dispose();
  }

  void _sayFront() {
    final x = _left?.firstOrNull;
    if (mounted && _aloud && x != null && !_turned) {
      unawaited(sayAloud(context, x.said, _lang));
    }
  }

  void _show() {
    setState(() => _open = true);
    final x = _left!.first;
    if (_aloud && _turned) unawaited(sayAloud(context, x.said, _lang));
  }

  Future<void> _answer(bool right) async {
    final v = context.vault;
    final x = _left!.first;
    final n = v.get(widget.nodeId);
    unawaited(SayText.instance.stop());
    setState(() {
      _open = false;
      _left!.removeAt(0);
      if (right) {
        _right++;
      } else {
        _missed.add(x.id);
        // Again after a few others.
        _left!.insert(_left!.length < 3 ? _left!.length : 3, x);
      }
    });
    _sayFront();
    // Remembered only after a miss: it stays among the new.
    if (n == null || right && _missed.contains(x.id)) return;
    final s = PhraseSet.of(n);
    s
        .withItems([
          for (final i in s.items)
            i.id == x.id ? i.answered(right, dayOf(DateTime.now())) : i,
        ])
        .into(n);
    await v.save(n, touch: false);
  }

  void _set(String key, bool on) {
    context.app.keepView(key, on);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final left = _left!;
    final done = left.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(done ? 'Готово' : '${_right + 1} из $_count'),
        actions: [
          if (!done)
            PopupMenuButton<String>(
              key: const Key('learnMenu'),
              onSelected: (x) => x == 'turned'
                  ? _set('learnTurned', !_turned)
                  : _set('learnAloud', !_aloud),
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                  value: 'turned',
                  checked: _turned,
                  child: const Text('Сначала показывать перевод'),
                ),
                CheckedPopupMenuItem(
                  value: 'aloud',
                  checked: _aloud,
                  child: const Text('Произносить самому'),
                ),
              ],
            ),
        ],
      ),
      body: SafeArea(child: done ? _end(context) : _card(context, left.first)),
    );
  }

  Widget _card(BuildContext context, Phrase x) {
    final front = _turned ? x.means : x.said;
    final back = _turned ? x.said : x.means;
    final side = _turned && !_open;
    return Column(
      children: [
        LinearProgressIndicator(
          value: _count == 0 ? 0 : _right / _count,
          minHeight: 4,
        ),
        Expanded(
          child: GestureDetector(
            key: const Key('learnCard'),
            behavior: HitTestBehavior.opaque,
            onTap: _open ? null : _show,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: NColors.panel,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Text(
                        front,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: front.length > 40 ? 24 : 32,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (!side) SayButton(x.said, _lang, size: 30),
                      if (_open) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Divider(indent: 60, endIndent: 60),
                        ),
                        Text(
                          back,
                          key: const Key('learnBack'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: back.length > 40 ? 20 : 26,
                            color: context.accent,
                            height: 1.3,
                          ),
                        ),
                        if (x.note.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text(
                              x.note,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: NColors.textDim,
                                fontSize: 16,
                              ),
                            ),
                          ),
                      ] else
                        Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: Text(
                            'Вспомните и нажмите',
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Row(
            children: _open
                ? [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('learnNo'),
                        style: _tall,
                        onPressed: () => unawaited(_answer(false)),
                        child: const Text('Не помню'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        key: const Key('learnYes'),
                        style: _tall,
                        onPressed: () => unawaited(_answer(true)),
                        child: const Text('Помню'),
                      ),
                    ),
                  ]
                : [
                    Expanded(
                      child: FilledButton.tonal(
                        key: const Key('learnShow'),
                        style: _tall,
                        onPressed: _show,
                        child: const Text('Показать'),
                      ),
                    ),
                  ],
          ),
        ),
      ],
    );
  }

  static final _tall = ButtonStyle(
    minimumSize: WidgetStateProperty.all(const Size.fromHeight(54)),
  );

  Widget _end(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.task_alt, size: 72, color: context.accent),
          const SizedBox(height: 16),
          Text(
            _count == 0
                ? 'На сегодня повторять нечего'
                : 'С первого раза: ${_count - _missed.length} из $_count',
            key: const Key('learnEnd'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20),
          ),
          const SizedBox(height: 8),
          Text(
            'Что вспомнили, спрошу позже: через день, три, неделю и дальше. '
            'Остальное — уже сегодня',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('learnClose'),
            onPressed: () => Navigator.pop(context),
            child: const Text('К набору'),
          ),
        ],
      ),
    ),
  );
}
