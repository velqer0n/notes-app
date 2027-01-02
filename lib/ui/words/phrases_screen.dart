import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/phrases.dart';
import '../../data/translate_text.dart';
import '../../services/say_text.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import '../theme.dart';
import '../widgets/up_button.dart';
import 'learn_screen.dart';
import 'phrase_sets_screen.dart' show addFromElsewhere;
import 'quick_translate.dart';
import 'say.dart';
import 'word_sheet.dart';

/// One set: its phrases, and the way to learn them.
class PhrasesScreen extends StatefulWidget {
  final String nodeId;
  const PhrasesScreen({super.key, required this.nodeId});

  @override
  State<PhrasesScreen> createState() => _PhrasesScreenState();
}

class _PhrasesScreenState extends State<PhrasesScreen> {
  final _find = TextEditingController();
  bool _finding = false;

  @override
  void dispose() {
    unawaited(SayText.instance.stop());
    _find.dispose();
    super.dispose();
  }

  Future<void> _put(Node n, PhraseSet s) async {
    s.into(n);
    await context.vault.save(n);
    if (mounted) setState(() {});
  }

  Future<void> _edit(Node n, [Phrase? x]) async {
    final s = PhraseSet.of(n);
    final got = await showModalBottomSheet<Phrase>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PhraseForm(x, lang: s.lang, own: s.own),
    );
    if (got == null || !mounted) return;
    final now = PhraseSet.of(n);
    await _put(
      n,
      now.withItems(
        x == null
            ? [...now.items, got]
            : [for (final i in now.items) i.id == x.id ? got : i],
      ),
    );
  }

  Future<void> _drop(Node n, Phrase x) async {
    final s = PhraseSet.of(n);
    final at = s.items.indexWhere((i) => i.id == x.id);
    if (at < 0) return;
    await _put(n, s.withItems([...s.items]..removeAt(at)));
    Toasts.instance.show(
      'Убрано: ${x.said}',
      action: ToastAction('ОТМЕНИТЬ', () {
        final now = PhraseSet.of(n);
        unawaited(
          _put(
            n,
            now.withItems(
              [...now.items]..insert(at.clamp(0, now.items.length), x),
            ),
          ),
        );
      }),
    );
  }

  Future<void> _learn({bool all = false}) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => LearnScreen(nodeId: widget.nodeId, all: all),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _menu(Node n, String what) async {
    final s = PhraseSet.of(n);
    switch (what) {
      case 'name':
        final t = await promptText(
          context,
          'Название набора',
          initial: n.title,
          required: true,
        );
        if (t == null || !mounted) return;
        n.title = t.trim();
        await _put(n, s);
      case 'lang':
        final l = await showDialog<String>(
          context: context,
          builder: (c) => SimpleDialog(
            title: const Text('Язык набора'),
            children: [
              for (final e in translateLangs.entries)
                if (e.key != s.own)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(c, e.key),
                    child: Text(e.value),
                  ),
            ],
          ),
        );
        if (l != null) await _put(n, PhraseSet(s.items, lang: l, own: s.own));
      case 'more':
        await addFromElsewhere(context, into: n);
        if (mounted) setState(() {});
      case 'anew':
        if (await confirm(
          context,
          'Учить заново?',
          message: 'Слова останутся, забудется только то, что уже выучено.',
          ok: 'ЗАНОВО',
        )) {
          await _put(n, s.withItems([for (final x in s.items) x.forgotten()]));
        }
      case 'share':
        final services = context.services;
        final name = n.displayTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
        final f = File('${(await services.tempDir()).path}/$name.txt');
        await f.writeAsString(phrasesText(s, n.displayTitle));
        await services.shareFile(f);
      case 'card':
        await openNode(context, n, card: true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.vault,
    builder: (context, _) {
      final n = context.vault.get(widget.nodeId);
      if (n == null || n.isTrashed) return const Scaffold();
      final s = PhraseSet.of(n);
      final q = _find.text.trim().toLowerCase();
      final l = [
        for (final x in s.items)
          if (q.isEmpty ||
              '${x.said}\n${x.means}\n${x.note}'.toLowerCase().contains(q))
            x,
      ];
      return Scaffold(
        appBar: AppBar(
          title: _finding
              ? TextField(
                  key: const Key('phraseFind'),
                  controller: _find,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Найти в наборе',
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() {}),
                )
              : Text(n.displayTitle),
          actions: [
            if (s.items.length > 8)
              IconButton(
                tooltip: _finding ? 'Закрыть поиск' : 'Найти',
                icon: Icon(_finding ? Icons.close : Icons.search),
                onPressed: () => setState(() {
                  _finding = !_finding;
                  _find.clear();
                }),
              ),
            PopupMenuButton<String>(
              key: const Key('phrasesMenu'),
              onSelected: (x) => unawaited(_menu(n, x)),
              itemBuilder: (_) => [
                for (final (id, icon, name) in [
                  ('more', Icons.playlist_add, 'Добавить списком'),
                  ('name', Icons.edit_outlined, 'Название'),
                  ('lang', Icons.language, 'Язык набора'),
                  if (s.begun > 0) ('anew', Icons.restart_alt, 'Учить заново'),
                  if (s.items.isNotEmpty)
                    ('share', Icons.share_outlined, 'Поделиться файлом'),
                  ('card', Icons.description_outlined, 'Открыть как заметку'),
                ])
                  PopupMenuItem(
                    value: id,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(icon),
                      title: Text(name),
                    ),
                  ),
              ],
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          key: const Key('phraseAdd'),
          tooltip: 'Добавить слово или фразу',
          onPressed: () => unawaited(_edit(n)),
          child: const Icon(Icons.add),
        ),
        body: SafeArea(
          child: s.items.isEmpty
              ? _empty(n)
              : Column(
                  children: [
                    if (!_finding) _head(s),
                    Expanded(
                      child: UpButton(
                        child: ListView.builder(
                          key: const Key('phraseList'),
                          padding: const EdgeInsets.only(bottom: 88),
                          itemCount: l.length,
                          itemBuilder: (_, i) => _row(n, s, l[i]),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      );
    },
  );

  Widget _empty(Node n) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.style_outlined, size: 64, color: NColors.textDim),
          const SizedBox(height: 12),
          const Text('Здесь пока пусто', style: TextStyle(fontSize: 18)),
          const SizedBox(height: 6),
          Text(
            'Добавляйте по одному кнопкой «+»: перевод подставится сам. '
            'Или вставьте сразу целый список',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const Key('phrasesMore'),
            icon: const Icon(Icons.playlist_add),
            label: const Text('Добавить списком'),
            onPressed: () => unawaited(_menu(n, 'more')),
          ),
        ],
      ),
    ),
  );

  Widget _head(PhraseSet s) {
    final now = s.round(dayOf(DateTime.now())).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: s.known / s.items.length,
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Выучено ${s.known} из ${s.items.length}',
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('phrasesLearn'),
                  icon: const Icon(Icons.style),
                  label: Text(now > 0 ? 'Учить · $now' : 'Повторить всё'),
                  onPressed: () => unawaited(_learn(all: now == 0)),
                ),
              ),
              if (now > 0 && s.begun > 0) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const Key('phrasesAll'),
                  onPressed: () => unawaited(_learn(all: true)),
                  child: const Text('Все подряд'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _row(Node n, PhraseSet s, Phrase x) => ListTile(
    key: Key('phrase_${x.id}'),
    title: Text(x.said, style: const TextStyle(fontSize: 17)),
    subtitle: Text(
      [x.means, if (x.note.isNotEmpty) x.note].join('\n'),
      style: TextStyle(color: NColors.textDim),
    ),
    leading: Tooltip(
      message: x.known
          ? 'Выучено'
          : x.step > 0
          ? 'Учится'
          : 'Новое',
      child: Icon(
        x.known
            ? Icons.check_circle
            : x.step > 0
            ? Icons.timelapse
            : Icons.circle_outlined,
        size: 20,
        color: x.step > 0 ? context.accent : NColors.textDim,
      ),
    ),
    minLeadingWidth: 24,
    trailing: SayButton(x.said, s.lang),
    onTap: () => unawaited(_open(n, s, x)),
  );

  Future<void> _open(Node n, PhraseSet s, Phrase x) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: WordText(
                      x.said,
                      key: const Key('phraseWords'),
                      style: const TextStyle(fontSize: 24, height: 1.3),
                      onWord: (w) => unawaited(showWord(c, w, lang: s.lang)),
                    ),
                  ),
                  SayButton(x.said, s.lang, size: 28),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                x.means,
                style: TextStyle(fontSize: 18, color: context.accent),
              ),
              if (x.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(x.note, style: TextStyle(color: NColors.textDim)),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Нажмите на слово, чтобы увидеть значения',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  TextButton.icon(
                    key: const Key('phraseCopy'),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Копировать'),
                    onPressed: () => Navigator.pop(c, 'copy'),
                  ),
                  TextButton.icon(
                    key: const Key('phraseDrop'),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Убрать'),
                    onPressed: () => Navigator.pop(c, 'drop'),
                  ),
                  TextButton.icon(
                    key: const Key('phraseEdit'),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Изменить'),
                    onPressed: () => Navigator.pop(c, 'edit'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (r) {
      case 'copy':
        await context.services.copy(x.said);
        if (mounted) showSnack(context, 'Скопировано');
      case 'drop':
        await _drop(n, x);
      case 'edit':
        await _edit(n, x);
    }
  }
}

/// A phrase by hand: the translation comes by itself when it is asked for.
class PhraseForm extends StatefulWidget {
  final Phrase? was;
  final String lang, own;
  const PhraseForm(
    this.was, {
    super.key,
    required this.lang,
    required this.own,
  });
  @override
  State<PhraseForm> createState() => _PhraseFormState();
}

class _PhraseFormState extends State<PhraseForm> {
  late final _said = TextEditingController(text: widget.was?.said);
  late final _means = TextEditingController(text: widget.was?.means);
  late final _note = TextEditingController(text: widget.was?.note);
  bool _busy = false;

  @override
  void dispose() {
    _said.dispose();
    _means.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Whichever side is empty is made of the other.
  Future<void> _fill() async {
    final back = _said.text.trim().isEmpty;
    final (from, to) = back ? (_means, _said) : (_said, _means);
    if (from.text.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    final r = await quickTranslate(
      context,
      from.text.trim(),
      from: back ? widget.own : widget.lang,
      to: back ? widget.lang : widget.own,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r != null && r.isNotEmpty) to.text = r;
    });
  }

  Widget _field(String key, TextEditingController c, String label) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: Key(key),
      controller: c,
      autofocus: key == 'pfSaid' && widget.was == null,
      minLines: 1,
      maxLines: 4,
      textCapitalization: TextCapitalization.sentences,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final a = _said.text.trim(), b = _means.text.trim();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.was == null ? 'Новое слово или фраза' : 'Изменить',
                style: const TextStyle(fontSize: 18),
              ),
              _field('pfSaid', _said, translateLangs[widget.lang]!),
              _field('pfMeans', _means, translateLangs[widget.own]!),
              _field('pfNote', _note, 'Чтение или пример, если нужно'),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (a.isEmpty != b.isEmpty)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('pfFill'),
                        onPressed: _busy ? null : () => unawaited(_fill()),
                        icon: _busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.translate, size: 18),
                        label: const Text('Перевести'),
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('pfSave'),
                    onPressed: a.isEmpty || b.isEmpty
                        ? null
                        : () => Navigator.pop(
                            context,
                            (widget.was ?? Phrase(newId(), '', '')).put(
                              said: a,
                              means: b,
                              note: _note.text.trim(),
                            ),
                          ),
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
}
