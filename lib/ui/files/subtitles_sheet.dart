import '../part_lock.dart';
import '../../data/translate_text.dart' show guessLang;
import '../../services/background_work.dart';
import '../../services/text_translate.dart';
import '../manga/page_words_screen.dart' show LangLine;
import '../smart_choice.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/models.dart';
import '../../data/subtitles.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// Subtitles of [video]: which file, how much later, and every phrase to go
/// to. [cues] are those shown now.
class SubtitlesSheet extends StatefulWidget {
  final Node node;
  final Attachment video;
  final List<Cue> cues;
  final Duration shift;
  final Duration at;
  final void Function(Duration) onShift;
  final void Function(Duration) onGo;

  /// Another file was chosen, or none.
  final Future<List<Cue>> Function() onChanged;
  const SubtitlesSheet({
    super.key,
    required this.node,
    required this.video,
    required this.cues,
    required this.shift,
    required this.at,
    required this.onShift,
    required this.onGo,
    required this.onChanged,
  });

  @override
  State<SubtitlesSheet> createState() => _SubtitlesSheetState();
}

class _SubtitlesSheetState extends State<SubtitlesSheet> {
  late List<Cue> _cues = widget.cues;
  late Duration _shift = widget.shift;
  String _find = '';

  Future<void> _choose(String id) async {
    final vault = context.vault;
    chooseSubtitles(widget.node, widget.video, id);
    await vault.save(widget.node, touch: false);
    final got = await widget.onChanged();
    if (mounted) setState(() => _cues = got);
  }

  Future<void> _fromPhone() async {
    final vault = context.vault;
    final services = context.services;
    final files = await services.pickFiles();
    if (files.isEmpty) return;
    final f = files.first;
    try {
      final name = p.basename(f.path);
      if (!looksLikeSubtitles(name)) {
        if (mounted) showSnack(context, 'Нужен файл .srt, .ass или .vtt');
        return;
      }
      final a = await vault.addFileAttachment(
        widget.node,
        f,
        kind: AttachmentKind.file,
        name: name,
      );
      if (mounted) await _choose(a.id);
    } finally {
      for (final x in files) {
        await services.discardPicked(x);
      }
    }
  }

  Widget _translateLine(Attachment now) {
    final work = _job.taskOf(now.id);
    return ListTile(
      key: const Key('subsTranslate'),
      dense: true,
      leading: const Icon(Icons.translate),
      title: work == null
          ? const Locked({Needs.translate}, child: Text('Перевести'))
          : Text('Перевожу: ${work.line}'),
      subtitle: Text(
        work == null
            ? 'Новым файлом рядом, на телефоне, без интернета'
            : 'Окно можно закрыть',
      ),
      trailing: work == null
          ? null
          : TextButton(
              onPressed: () => BackgroundWork.instance.stop(work),
              child: const Text('СТОП'),
            ),
      onTap: work == null ? () => _translate(now) : null,
    );
  }

  late final _job = TextTranslator.of(context.vault);
  bool _heard = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_heard) return;
    _heard = true;
    _job.addListener(_moved);
  }

  @override
  void dispose() {
    _job.removeListener(_moved);
    super.dispose();
  }

  String? _shown;
  Future<void> _moved() async {
    if (!mounted) return;
    // A translation is ready: its phrases are shown at once.
    final id = subtitlesOf(widget.node, widget.video)?.id;
    if (id != _shown) {
      _shown = id;
      final got = await widget.onChanged();
      if (!mounted) return;
      _cues = got;
    }
    setState(() {});
  }

  Future<void> _translate(Attachment subs) async {
    final s = context.services;
    if (s.lightTranslator == null) {
      return showSnack(
        context,
        'Переводчик работает только на телефоне с Android',
      );
    }
    var from = guessLang(_cues.take(80).map((c) => c.text).join('\n')) ?? 'en';
    var to = from == 'ru' ? 'en' : 'ru';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Перевести субтитры'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LangLine('С какого', from, (x) => set(() => from = x)),
                LangLine('На какой', to, (x) => set(() => to = x)),
                SmartChoice(onChanged: () => c.mounted ? set(() {}) : null),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('ОТМЕНА'),
            ),
            TextButton(
              key: const Key('subsGo'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ПЕРЕВЕСТИ'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (from == to) return showSnack(context, 'Выберите разные языки');
    if (!await translatorReady(context, from: from, to: to) || !mounted) {
      return;
    }
    _shown = subs.id;
    unawaited(
      _job.subtitles(
        s,
        widget.node,
        widget.video,
        subs,
        from: from,
        to: to,
        smart: smartOn(context, from: from, to: to),
      ),
    );
  }

  static String _time(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    return '${h > 0 ? '$h:' : ''}${two(d.inMinutes % 60)}:'
        '${two(d.inSeconds % 60)}';
  }

  void _later(int ms) {
    setState(() => _shift += Duration(milliseconds: ms));
    widget.onShift(_shift);
  }

  @override
  Widget build(BuildContext context) {
    final all = subtitlesFor(widget.node, widget.video);
    final now = subtitlesOf(widget.node, widget.video);
    final w = _find.toLowerCase();
    final shown = [
      for (final c in _cues)
        if (w.isEmpty || c.text.toLowerCase().contains(w)) c,
    ];
    final sec = (_shift.inMilliseconds / 1000)
        .toStringAsFixed(1)
        .replaceFirst('.', ',');
    final head = [
      for (final a in all)
        ListTile(
          key: Key('subs_${a.id}'),
          dense: true,
          leading: Icon(
            a.id == now?.id
                ? Icons.radio_button_checked
                : Icons.radio_button_off,
            color: a.id == now?.id ? context.accent : null,
          ),
          title: Text(a.name),
          onTap: () => _choose(a.id),
        ),
      if (all.isNotEmpty)
        ListTile(
          key: const Key('subsOff'),
          dense: true,
          leading: Icon(
            now == null ? Icons.radio_button_checked : Icons.radio_button_off,
            color: now == null ? context.accent : null,
          ),
          title: const Text('Не показывать'),
          onTap: () => _choose(''),
        ),
      ListTile(
        key: const Key('subsPhone'),
        dense: true,
        leading: const Icon(Icons.file_open_outlined),
        title: const Text('Взять файл с телефона'),
        subtitle: const Text(
          '.srt, .ass, .vtt; с тем же именем, что у видео, подхватится сам',
        ),
        onTap: _fromPhone,
      ),
      if (now != null && _cues.isNotEmpty) _translateLine(now),
      if (_cues.isNotEmpty) ...[
        ListTile(
          dense: true,
          leading: const Icon(Icons.timer_outlined),
          title: Text(
            _shift == Duration.zero
                ? 'Вовремя'
                : _shift.isNegative
                ? 'Раньше на ${sec.substring(1)} с'
                : 'Позже на $sec с',
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: const Key('subsEarlier'),
                tooltip: 'Раньше',
                icon: const Icon(Icons.remove),
                onPressed: () => _later(-500),
              ),
              IconButton(
                key: const Key('subsLater'),
                tooltip: 'Позже',
                icon: const Icon(Icons.add),
                onPressed: () => _later(500),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            key: const Key('subsWords'),
            decoration: const InputDecoration(
              hintText: 'Найти фразу',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
            onChanged: (s) => setState(() => _find = s.trim()),
          ),
        ),
      ] else if (now != null)
        const ListTile(title: Text('В этом файле нет фраз со временем')),
    ];
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          children: [
            const ListTile(title: Text('Субтитры')),
            Expanded(
              child: ListView.builder(
                itemCount: head.length + shown.length,
                itemBuilder: (_, i) {
                  if (i < head.length) return head[i];
                  final c = shown[i - head.length];
                  final from = c.from + _shift, to = c.to + _shift;
                  final on = from <= widget.at && widget.at < to;
                  return ListTile(
                    key: Key('subsCue_${c.from.inMilliseconds}'),
                    dense: true,
                    selected: on,
                    leading: Text(
                      _time(from.isNegative ? Duration.zero : from),
                      style: TextStyle(color: NColors.textDim),
                    ),
                    title: Text(c.text),
                    onTap: () {
                      Navigator.pop(context);
                      widget.onGo(from.isNegative ? Duration.zero : from);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Phrases of the file chosen for [video] in [node].
Future<List<Cue>> readSubtitles(
  BuildContext context,
  Node node,
  Attachment video,
) async {
  final f = subtitlesOf(node, video);
  if (f == null) return const [];
  try {
    return parseSubtitles(
      decodeSubtitles(await context.vault.readAttachment(f.id)),
    );
  } catch (_) {
    return const [];
  }
}
