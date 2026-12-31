import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart' show addWords;
import '../../data/translate_text.dart';
import '../../services/light_translator.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../photo_translate.dart';
import '../smart_choice.dart';
import '../theme.dart';

/// An ordinary translator: a text in, a text out, all of it on the phone.
class TranslatorScreen extends StatefulWidget {
  final String text;
  const TranslatorScreen({super.key, this.text = ''});

  @override
  State<TranslatorScreen> createState() => _TranslatorScreenState();
}

class _TranslatorScreenState extends State<TranslatorScreen> {
  late final _in = TextEditingController(text: widget.text);
  final _out = TextEditingController();

  /// Null = by the letters of the text.
  String? _from;
  String _to = 'ru';
  List<Translated> _past = [];
  bool _asked = false, _busy = false;

  /// What the text was taken for last.
  String? _had;

  final _warmed = <String>{};

  /// The networks are got ready while the text is typed.
  void _warm() {
    if (_in.text.trim().length < 2 || smartOn(context)) return;
    final from = _source;
    if (from != _to && _warmed.add('$from-$_to')) {
      unawaited(warmLight(context.services, from, _to));
    }
  }

  /// The languages follow what is written.
  void _follow() {
    final l = langsFor(_in.text, _from, _to, had: _had);
    _from = l.from;
    _to = l.to;
    _had = guessLang(_in.text);
    _warm();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_recall());
  }

  Future<void> _recall() async {
    final l = await context.vault.readTranslated();
    if (!mounted) return;
    setState(() {
      _past = l;
      if (l.isNotEmpty) _to = l.first.to;
      _follow();
    });
  }

  @override
  void dispose() {
    _in.dispose();
    _out.dispose();
    super.dispose();
  }

  String get _source => _from ?? guessLang(_in.text) ?? 'en';

  /// The smart one made what is shown: it can try by another way.
  bool _smart = false;

  /// [around]: by way of English.
  Future<void> _translate({bool around = false}) async {
    final text = _in.text.trim();
    final engine = context.services.lightTranslator;
    if (text.isEmpty || _busy) return;
    if (engine == null) {
      showSnack(context, 'Переводчик работает только на телефоне с Android');
      return;
    }
    FocusScope.of(context).unfocus();
    final from = _source;
    var to = _to;
    // «On what language» was meant for another text.
    if (from == to) to = from == 'ru' ? 'en' : 'ru';
    final vault = context.vault;
    if (!await translatorReady(context, from: from, to: to) || !mounted) return;
    final brain = smartOn(context) ? context.services.smartTranslator : null;
    final part = LightPart(lightWays(from, to));
    if (brain == null) await part.look(context.services);
    if (!mounted) return;
    setState(() {
      _busy = true;
      _to = to;
    });
    try {
      final (r, whole) = brain != null
          ? await smartText(brain, text, from: from, to: to, around: around)
          : (
              await translateText(
                text,
                (l) => engine.translate(part.dir!, part.ways, l),
              ),
              true,
            );
      final past = withTranslated(
        await vault.readTranslated(),
        Translated(from, to, text, r, DateTime.now().millisecondsSinceEpoch),
      );
      await vault.saveTranslated(past);
      if (!mounted) return;
      setState(() {
        _out.text = r;
        _past = past;
        _smart = brain != null;
      });
      if (!whole) {
        showSnack(
          context,
          'Часть строк умный не перевёл, они оставлены как были. '
          'Попробуйте лёгким',
        );
      }
    } on PlatformException {
      if (mounted) {
        showSnack(
          context,
          'Не хватило памяти телефона. Закройте другие приложения и '
          'попробуйте ещё раз',
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Не перевелось: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _swap() => setState(() {
    final from = _source;
    if (_out.text.isNotEmpty) {
      final t = _in.text;
      _in.text = _out.text;
      _out.text = t;
    }
    _from = _from == null ? null : _to;
    _to = from;
    _had = guessLang(_in.text);
  });

  void _show(Translated x) => setState(() {
    _in.text = x.text;
    _out.text = x.result;
    _from = null;
    _to = x.to;
    _had = guessLang(x.text);
  });

  Future<void> _toNote() async {
    final vault = context.vault;
    final n = await vault.createNode(NodeType.note, null, title: 'Перевод');
    addWords(n, _out.text.trim());
    await vault.save(n);
    if (mounted) unawaited(openNode(context, n));
  }

  Future<void> _history() async {
    final x = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * .8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Что переводили'),
                subtitle: const Text('Хранится зашифрованным, как заметки'),
                trailing: TextButton(
                  key: const Key('trClear'),
                  onPressed: () => Navigator.pop(c, 'clear'),
                  child: const Text('ОЧИСТИТЬ'),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (i, t) in _past.indexed)
                      ListTile(
                        key: Key('trPast_$i'),
                        title: Text(
                          t.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          t.result,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(c, t),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (x is Translated) _show(x);
    if (x == 'clear') {
      await context.vault.saveTranslated(const []);
      if (mounted) setState(() => _past = []);
    }
  }

  Widget _lang(String key, String? v, void Function(String?) set, bool any) =>
      Expanded(
        child: DropdownButton<String?>(
          key: Key(key),
          value: v,
          isExpanded: true,
          underline: const SizedBox(),
          items: [
            if (any)
              DropdownMenuItem(
                value: null,
                child: Text(
                  switch (guessLang(_in.text)) {
                    final g? => 'Сам: ${translateLangs[g]!.toLowerCase()}',
                    _ => 'Сам определит',
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final e in translateLangs.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(
                  e.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (x) => setState(() {
            set(x);
            _out.clear();
            _had = guessLang(_in.text);
          }),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const box = OutlineInputBorder();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Переводчик'),
        actions: [
          if (_past.isNotEmpty)
            IconButton(
              key: const Key('trHistory'),
              tooltip: 'Что переводили',
              icon: const Icon(Icons.history),
              onPressed: _history,
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Row(
              children: [
                _lang('trFrom', _from, (x) => _from = x, true),
                IconButton(
                  key: const Key('trSwap'),
                  tooltip: 'Поменять местами',
                  icon: const Icon(Icons.swap_horiz),
                  onPressed: _swap,
                ),
                _lang('trTo', _to, (x) => _to = x!, false),
              ],
            ),
            SmartChoice(onChanged: () => mounted ? setState(() {}) : null),
            const SizedBox(height: 8),
            TextField(
              key: const Key('trIn'),
              controller: _in,
              // The old translation is not of this text.
              onChanged: (_) => setState(() {
                _out.clear();
                _follow();
              }),
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                border: box,
                hintText: 'Что перевести',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton.icon(
                  key: const Key('trPaste'),
                  icon: const Icon(Icons.content_paste, size: 18),
                  label: const Text('Вставить'),
                  onPressed: () async {
                    final d = await Clipboard.getData(Clipboard.kTextPlain);
                    final t = d?.text ?? '';
                    if (t.isNotEmpty && mounted) {
                      setState(() {
                        _in.text = t;
                        _out.clear();
                        _follow();
                      });
                    }
                  },
                ),
                TextButton.icon(
                  key: const Key('trPhoto'),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('С фото'),
                  onPressed: () => unawaited(
                    translateFromPhone(context, from: _from ?? '', to: _to),
                  ),
                ),
                FilledButton.icon(
                  key: const Key('trGo'),
                  onPressed: _busy ? null : () => _translate(),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.translate, size: 18),
                  label: Text(_busy ? 'Перевожу…' : 'Перевести'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListenableBuilder(
              listenable: _out,
              builder: (context, _) => _out.text.isEmpty
                  ? Text(
                      'Переводит сам телефон, текст никуда не отправляется. '
                      'Интернет нужен один раз, чтобы скачать язык.',
                      style: TextStyle(color: NColors.textDim),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const Key('trOut'),
                          controller: _out,
                          minLines: 4,
                          maxLines: null,
                          decoration: InputDecoration(
                            border: box,
                            labelText: translateLangs[_to],
                          ),
                        ),
                        Wrap(
                          children: [
                            TextButton.icon(
                              key: const Key('trCopy'),
                              icon: const Icon(Icons.copy, size: 18),
                              label: const Text('Копировать'),
                              onPressed: () async {
                                await context.services.copy(_out.text);
                                if (context.mounted) {
                                  showSnack(context, 'Скопировано');
                                }
                              },
                            ),
                            // Straight it goes from a language to a
                            // language: by way of English it may come out
                            // better, or worse.
                            if (_smart && _source != 'en' && _to != 'en')
                              TextButton.icon(
                                key: const Key('trOther'),
                                icon: const Icon(Icons.alt_route, size: 18),
                                label: const Text('Перевести иначе'),
                                onPressed: _busy
                                    ? null
                                    : () => _translate(around: true),
                              ),
                            TextButton.icon(
                              key: const Key('trNote'),
                              icon: const Icon(Icons.note_add, size: 18),
                              label: const Text('В новую заметку'),
                              onPressed: _toNote,
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
