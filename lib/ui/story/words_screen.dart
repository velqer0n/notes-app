import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/speech.dart';
import '../../services/read_aloud.dart';
import '../../services/voice_store.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// Keeps a word of the dictionary; null [say] takes it out.
Future<void> keepWord(BuildContext context, String word, String? say) async {
  final app = context.app;
  final speech = app.vault.settings.speech;
  final words = wordsOf(speech);
  say == null ? words.remove(word) : words[word] = say;
  await app.updateSettings(
    app.vault.settings.copyWith(speech: {...speech, 'words': words}),
  );
  if (ReadAloud.instance.active) unawaited(ReadAloud.instance.refresh());
}

/// «Читать как…»: the word, how to say it, and a button to hear it.
Future<void> editWord(BuildContext context, {String word = ''}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _WordSheet(word),
    );

class _WordSheet extends StatefulWidget {
  final String word;
  const _WordSheet(this.word);

  @override
  State<_WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends State<_WordSheet> {
  late final _word = TextEditingController(
    text: widget.word.replaceAll('*', ''),
  );
  final _say = TextEditingController();
  late bool _ends = widget.word.endsWith('*');
  bool _ready = false, _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final words = wordsOf(context.vault.settings.speech);
    final w = widget.word.toLowerCase();
    if (words.containsKey('$w*')) _ends = true;
    _say.text = words[w] ?? words['$w*'] ?? '';
  }

  @override
  void dispose() {
    _word.dispose();
    _say.dispose();
    super.dispose();
  }

  Future<void> _hear() async {
    final services = context.services;
    final t = _say.text.trim().isEmpty ? _word.text : _say.text;
    setState(() => _busy = true);
    final ok = await ReadAloud.instance.tryOut(services, t, VoiceRole('F1'));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) showSnack(context, 'Не вышло прочитать');
  }

  Future<void> _keep() async {
    final w = _word.text.trim().toLowerCase();
    final say = _say.text.trim();
    if (w.isEmpty || say.isEmpty) return;
    final old = widget.word.toLowerCase().replaceAll('*', '');
    final nav = Navigator.of(context);
    // The same word may have been kept with endings, or without.
    if (old.isNotEmpty) {
      final words = wordsOf(context.vault.settings.speech);
      for (final k in [old, '$old*']) {
        if (words.containsKey(k)) await keepWord(context, k, null);
        if (!mounted) return;
      }
    }
    await keepWord(context, _ends ? '$w*' : w, say);
    nav.pop();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      12 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('wordText'),
              controller: _word,
              autofocus: widget.word.isEmpty,
              decoration: const InputDecoration(labelText: 'Слово'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('wordSay'),
              controller: _say,
              autofocus: widget.word.isNotEmpty,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Читать как',
                helperText:
                    'Пишите, как слышится: «Кьёраку» → «Кёраку». Можно '
                    'через дефис или удвоить букву',
                helperMaxLines: 3,
              ),
            ),
            CheckboxListTile(
              key: const Key('wordEnds'),
              contentPadding: EdgeInsets.zero,
              title: const Text('С любыми окончаниями'),
              subtitle: const Text(
                'Слово без окончания: «Айзен» поправит и «Айзена», «Айзену»',
              ),
              value: _ends,
              onChanged: (v) => setState(() => _ends = v!),
            ),
            Row(
              children: [
                if (VoiceStore.instance.ready)
                  TextButton.icon(
                    key: const Key('wordHear'),
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow),
                    label: const Text('Послушать'),
                    onPressed: _busy ? null : _hear,
                  ),
                const Spacer(),
                FilledButton(
                  key: const Key('wordKeep'),
                  onPressed: _say.text.trim().isEmpty ? null : _keep,
                  child: const Text('Сохранить'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// The user's own dictionary of the reading aloud.
class WordsScreen extends StatefulWidget {
  const WordsScreen({super.key});

  @override
  State<WordsScreen> createState() => _WordsScreenState();
}

class _WordsScreenState extends State<WordsScreen> {
  Map<String, String> get _words => wordsOf(context.vault.settings.speech);

  /// As text, a word a line: «слово = как читать».
  Future<void> _asText() async {
    final app = context.app;
    final t = await promptText(
      context,
      'Словарь текстом',
      initial: [
        for (final MapEntry(:key, :value) in _words.entries) '$key = $value',
      ].join('\n'),
      hint: 'слово = как читать',
      multiline: true,
    );
    if (t == null || !mounted) return;
    final words = <String, String>{};
    for (final l in t.split('\n')) {
      final i = l.indexOf('=');
      if (i < 1) continue;
      final w = l.substring(0, i).trim().toLowerCase();
      final say = l.substring(i + 1).trim();
      if (w.isNotEmpty && say.isNotEmpty) words[w] = say;
    }
    await app.updateSettings(
      app.vault.settings.copyWith(
        speech: {...app.vault.settings.speech, 'words': words},
      ),
    );
    if (ReadAloud.instance.active) unawaited(ReadAloud.instance.refresh());
    if (mounted) setState(() {});
  }

  Future<void> _edit([String word = '']) async {
    await editWord(context, word: word);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final words = _words.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Словарь'),
        actions: [
          IconButton(
            key: const Key('wordsText'),
            tooltip: 'Править текстом: скопировать, вставить',
            icon: const Icon(Icons.notes),
            onPressed: _asText,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        key: const Key('wordAdd'),
        onPressed: _edit,
        child: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Числа, даты, время, сокращения и букву «ё» приложение '
              'раскрывает само. Здесь — то, что голос всё равно читает '
              'неверно. Действует во всех рассказах. Слово из текста можно '
              'добавить, удержав его в читалке.',
              style: TextStyle(color: NColors.textDim, height: 1.35),
            ),
          ),
          for (final MapEntry(:key, :value) in words)
            ListTile(
              key: Key('word_$key'),
              title: Text('${key.replaceAll('*', '…')}  →  $value'),
              onTap: () => _edit(key),
              trailing: IconButton(
                tooltip: 'Убрать',
                icon: const Icon(Icons.close),
                onPressed: () async {
                  final app = context.app;
                  await keepWord(context, key, null);
                  if (mounted) setState(() {});
                  Toasts.instance.show(
                    'Слово убрано',
                    action: ToastAction('ВЕРНУТЬ', () {
                      final s = app.vault.settings;
                      unawaited(
                        app.updateSettings(
                          s.copyWith(
                            speech: {
                              ...s.speech,
                              'words': {...wordsOf(s.speech), key: value},
                            },
                          ),
                        ),
                      );
                      if (mounted) setState(() {});
                    }),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
