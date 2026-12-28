import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/replace.dart';
import '../../data/story.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/toasts.dart';

/// «Найти и заменить» in [node], with a way back. [reread]: what shows the
/// note takes it anew (called again when it is undone).
Future<void> openReplace(
  BuildContext context,
  Node node, {
  required VoidCallback reread,
  String find = '',
}) async {
  final vault = context.vault;
  // Every change puts new lists in, so the old ones stay whole.
  final was = Map<String, dynamic>.of(node.data);
  final n = await Navigator.push<int>(
    context,
    MaterialPageRoute(
      builder: (_) => ReplaceScreen(node: node, find: find),
    ),
  );
  if (n == null || n == 0) return;
  reread();
  Toasts.instance.show(
    'Заменено: $n',
    action: ToastAction('ОТМЕНИТЬ', () async {
      if (vault.isDisposed || vault.get(node.id) == null) return;
      node.data = was;
      await vault.save(node);
      reread();
    }),
  );
}

class ReplaceScreen extends StatefulWidget {
  final Node node;
  final String find;
  const ReplaceScreen({super.key, required this.node, this.find = ''});
  @override
  State<ReplaceScreen> createState() => _ReplaceScreenState();
}

class _ReplaceScreenState extends State<ReplaceScreen> {
  late final _what = TextEditingController(text: widget.find);
  final _to = TextEditingController();
  bool _word = false, _case = false;

  /// Places left as they are, by their number among the found.
  final _off = <int>{};
  late NoteReplace _r = _look();
  Timer? _wait;

  NoteReplace _look() => NoteReplace(
    widget.node,
    _what.text,
    _to.text,
    wholeWord: _word,
    matchCase: _case,
  );

  /// [anew]: other places are found, what was unticked means nothing now.
  void _again({bool anew = true}) {
    setState(() {
      _r = _look();
      if (!anew) return;
      _off
        ..clear()
        ..addAll([
          for (final (i, h) in _r.hits.indexed)
            if (h.link) i,
        ]);
    });
  }

  void _typed({bool anew = true}) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 250), () => _again(anew: anew));
  }

  @override
  void initState() {
    super.initState();
    if (widget.find.isNotEmpty) {
      _off.addAll([
        for (final (i, h) in _r.hits.indexed)
          if (h.link) i,
      ]);
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _what.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    // Typed a moment ago and not looked for yet: nothing else is replaced.
    if (_wait?.isActive ?? false) {
      _wait!.cancel();
      if (_r.what != _what.text) return _again();
      _again(anew: false);
    }
    final vault = context.vault;
    final before = widget.node.clone();
    final n = _r.apply({
      for (var i = 0; i < _r.hits.length; i++)
        if (!_off.contains(i)) i,
    });
    if (n > 0) {
      if (vault.settings.history) unawaited(vault.snapshot(before));
      await vault.save(widget.node);
    }
    if (mounted) Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final hits = _r.hits;
    final n = hits.length - _off.length;
    // Headings and places in one list: a book has thousands.
    final rows = <Object>[];
    String? where;
    for (final (i, h) in hits.indexed) {
      if (h.where != where) rows.add(where = h.where);
      rows.add(i);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Найти и заменить')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('replaceWhat'),
                  controller: _what,
                  autofocus: widget.find.isEmpty,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Найти'),
                  onChanged: (_) => _typed(),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('replaceTo'),
                  controller: _to,
                  decoration: const InputDecoration(labelText: 'Заменить на'),
                  onChanged: (_) => _typed(anew: false),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      key: const Key('replaceWord'),
                      label: const Text('Слово целиком'),
                      selected: _word,
                      onSelected: (v) {
                        _word = v;
                        _again();
                      },
                    ),
                    FilterChip(
                      key: const Key('replaceCase'),
                      label: const Text('Большие и малые'),
                      selected: _case,
                      onSelected: (v) {
                        _case = v;
                        _again();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: hits.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _what.text.isEmpty
                            ? '${isStory(widget.node) ? 'Меняет сразу во всех частях рассказа' : 'Меняет в тексте, разделах, списках и таблицах'}.\n'
                                  'Имя во всех падежах — по его основе: '
                                  '«Наташ» → «Маш».\n'
                                  'Лишние места можно снять галочкой, '
                                  'а всё вместе — отменить.'
                            : 'Не найдено',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (c, k) => switch (rows[k]) {
                      final int i => _place(i, hits[i]),
                      final x => Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: Text(
                          '$x',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    },
                  ),
          ),
          if (hits.isNotEmpty)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                child: Row(
                  children: [
                    TextButton(
                      key: const Key('replaceAll'),
                      onPressed: () => setState(
                        () => _off.isEmpty
                            ? _off.addAll([
                                for (var i = 0; i < hits.length; i++) i,
                              ])
                            : _off.clear(),
                      ),
                      child: Text(_off.isEmpty ? 'Снять все' : 'Отметить все'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        key: const Key('replaceDo'),
                        onPressed: n == 0 ? null : _apply,
                        child: Text(
                          _to.text.isEmpty
                              ? 'Удалить из текста: $n'
                              : 'Заменить: $n из ${hits.length}',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _place(int i, ReplaceHit h) {
    final on = !_off.contains(i);
    return CheckboxListTile(
      key: Key('hit_$i'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: on,
      onChanged: (v) => setState(() => v! ? _off.remove(i) : _off.add(i)),
      title: Text.rich(
        TextSpan(
          style: const TextStyle(fontSize: 15),
          children: [
            TextSpan(text: h.before),
            TextSpan(
              text: h.found,
              style: TextStyle(
                color: on ? NColors.danger : NColors.yellow,
                decoration: on ? TextDecoration.lineThrough : null,
              ),
            ),
            if (on)
              TextSpan(
                text: h.now,
                style: const TextStyle(
                  color: Color(0xFF81C784),
                  fontWeight: FontWeight.w600,
                ),
              ),
            TextSpan(text: h.after),
          ],
        ),
      ),
      subtitle: h.link
          ? Text(
              'это ссылка на заметку: после замены может никуда не вести',
              style: TextStyle(color: NColors.textDim),
            )
          : null,
    );
  }
}
