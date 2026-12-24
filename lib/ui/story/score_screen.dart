import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/score.dart';
import '../../data/story.dart';
import '../../data/vault.dart';
import '../../services/directed.dart';
import '../../services/read_aloud.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';

String scoreCount(Node node) {
  final n = readScore(scoreOf(node)).lines.length;
  return '$n ${manyWord(n, 'указание', 'указания', 'указаний')}';
}

/// «Разметка» of a story: pasted or written here, tried on the text at once,
/// and kept when one leaves.
class ScoreScreen extends StatefulWidget {
  final String nodeId;
  const ScoreScreen({super.key, required this.nodeId});

  @override
  State<ScoreScreen> createState() => _ScoreScreenState();
}

class _ScoreScreenState extends State<ScoreScreen> {
  late final Vault _vault = context.vault;
  late final Node node = _vault.get(widget.nodeId)!;
  late final _text = TextEditingController(text: scoreOf(node));
  final _focus = FocusNode();
  Directed? _tried;
  Timer? _soon;
  int _turn = 0;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_try());
  }

  @override
  void dispose() {
    _soon?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 500), () => unawaited(_try()));
  }

  Future<void> _try() async {
    final turn = ++_turn;
    if (_text.text.trim().isEmpty) {
      setState(() => _tried = null);
      return;
    }
    final text = _text.text;
    final d = await tryScore(_vault, node, text);
    // The voices named in the «@» lines are only tried here.
    final roles = takeRoles(text, castOf(_vault, node));
    if (!mounted || turn != _turn) return;
    setState(
      () => _tried = Directed(
        d.phrases,
        [...d.troubles, ...roles]..sort((a, b) => a.$1.compareTo(b.$1)),
        d.found,
        d.silent,
      ),
    );
  }

  Future<void> _keep() async {
    final now = _text.text.trim(), was = scoreOf(node);
    if (now == was || _vault.isDisposed) return;
    String at(String s) => [
      for (final l in s.split('\n'))
        if (l.trimLeft().startsWith('@')) l.trim(),
    ].join('\n');
    if (now.isEmpty) {
      node.data.remove('score');
    } else {
      node.data['score'] = now;
    }
    // Voices are taken once, when their lines change: later they may be
    // changed by hand in «Голоса рассказа».
    if (at(now) != at(was)) {
      final cast = castOf(_vault, node);
      takeRoles(now, cast, shared: castHome(_vault, node) != node);
      await saveCast(_vault, node, cast);
    }
    await _vault.save(node, touch: false);
    final r = ReadAloud.instance;
    if (r.nodeId == node.id) await r.refresh();
  }

  Future<void> _file() async {
    final files = await context.services.pickFiles();
    if (files.isEmpty || !mounted) return;
    final text = decodeTextFile(await files.first.readAsBytes());
    if (!mounted) return;
    if (_text.text.trim().isNotEmpty &&
        !await confirm(
          context,
          'Заменить разметку?',
          message: 'То, что здесь сейчас, уйдёт.',
          ok: 'Заменить',
        )) {
      return;
    }
    _text.text = text;
    await _try();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      showSnack(context, 'В буфере нет текста');
      return;
    }
    if (_text.text.trim().isNotEmpty &&
        !await confirm(
          context,
          'Заменить разметку?',
          message: 'То, что здесь сейчас, уйдёт.',
          ok: 'Заменить',
        )) {
      return;
    }
    _text.text = text;
    await _try();
  }

  Future<void> _ask() async {
    final text = scoreAsk(node, partNamesOf(node), castOf(_vault, node));
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showSnack(
        context,
        'Скопировано. Вставьте в чат, а его ответ принесите сюда',
      );
    }
  }

  void _toLine(int at) {
    final lines = _text.text.split('\n');
    if (at < 1 || at > lines.length) return;
    var from = 0;
    for (final l in lines.take(at - 1)) {
      from += l.length + 1;
    }
    _text.selection = TextSelection(
      baseOffset: from,
      extentOffset: from + lines[at - 1].length,
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final d = _tried;
    final empty = _text.text.trim().isEmpty;
    return PopScope(
      onPopInvokedWithResult: (did, _) {
        if (did) unawaited(_keep());
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Разметка'),
          actions: [
            IconButton(
              key: const Key('scorePaste'),
              tooltip: 'Вставить',
              icon: const Icon(Icons.content_paste),
              onPressed: _paste,
            ),
            IconButton(
              key: const Key('scoreFile'),
              tooltip: 'Из файла',
              icon: const Icon(Icons.file_open_outlined),
              onPressed: _file,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                key: const Key('scoreAsk'),
                leading: const Icon(Icons.copy_all_outlined),
                title: const Text('Скопировать правила и рассказ для чата'),
                subtitle: const Text(
                  'Он напишет разметку, вы вставите её сюда',
                ),
                onTap: _ask,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    key: const Key('scoreText'),
                    controller: _text,
                    focusNode: _focus,
                    onChanged: _changed,
                    expands: true,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    style: const TextStyle(fontSize: 14, height: 1.4),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText:
                          '#часть: Название\n'
                          '«Первые слова» | манера=приказ | пауза=1.5',
                    ),
                  ),
                ),
              ),
              if (d != null && !empty) _result(d),
            ],
          ),
        ),
      ),
    );
  }

  Widget _result(Directed d) {
    final n = d.found;
    final bad = d.troubles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: const Key('scoreState'),
          dense: true,
          leading: Icon(
            bad.isEmpty ? Icons.check_circle_outline : Icons.error_outline,
            color: bad.isEmpty ? null : Theme.of(context).colorScheme.error,
          ),
          title: Text(
            [
              'Нашлось в тексте: $n '
                  '${manyWord(n, 'строка', 'строки', 'строк')}',
              if (bad.isNotEmpty) 'не вышло: ${bad.length}',
            ].join(', '),
          ),
          subtitle: d.silent == 0
              ? null
              : const Text(
                  'Звуки, фон, место и повтор пока не слышны: '
                  'они появятся позже',
                ),
        ),
        if (bad.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final (at, what) in bad)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text('Строка $at: $what'),
                    onTap: () => _toLine(at),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
