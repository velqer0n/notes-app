import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_order.dart';
import '../../data/page_words.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../services/comic_voice.dart';
import '../../services/comic_words.dart';
import '../../services/extra_part.dart';
import '../../services/voice_store.dart';
import '../app_scope.dart';
import '../parts.dart';
import '../story/say_bar.dart' show rateLabel;
import '../story/voices_screen.dart';
import '../theme.dart';
import '../dialogs/dialogs.dart';
import '../widgets/picture_file.dart';

/// Begins to read [n] aloud from the page [page] of [c]; asks for what is
/// not on the phone yet.
Future<void> sayComic(BuildContext context, Node n, Chapter c, int page) async {
  final s = context.services, v = context.vault;
  final store = VoiceStore.instance;
  if (store.dir == null) await store.look(s);
  if (!context.mounted) return;
  if (!store.ready) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const VoicesScreen()),
    );
    if (!store.ready || !context.mounted) return;
  }
  // A translation is read as it is; a page without one is read first.
  final to = n.data['wordsLang'];
  if (!(to is String && c.words.containsKey(to)) &&
      !c.words.containsKey(readOnly)) {
    if (!await partReady(context, ExtraPart.pages) || !context.mounted) return;
  }
  await ComicVoice.instance.start(s, v, n, c.id, page);
}

const _rates = [0.75, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0];

/// What sounds and its buttons, at the bottom of the reader.
class ComicVoiceBar extends StatelessWidget {
  final Node node;
  const ComicVoiceBar(this.node, {super.key});

  @override
  Widget build(BuildContext context) {
    final r = ComicVoice.instance;
    return Material(
      color: Colors.black.withValues(alpha: 0.86),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                r.error ??
                    (r.now == null
                        ? 'Читаю страницу…'
                        : r.now!.bubble == null
                        ? 'Здесь ничего не говорят'
                        : r.now!.say),
                key: const Key('comicSaid'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: r.error == null ? Colors.white : NColors.yellow,
                ),
              ),
            ),
            IconButton(
              key: const Key('comicSayBack'),
              tooltip: 'Предыдущая фраза',
              color: Colors.white,
              icon: const Icon(Icons.skip_previous),
              onPressed: () => r.step(-1),
            ),
            IconButton(
              key: const Key('comicSayPlay'),
              tooltip: r.playing ? 'Пауза' : 'Дальше',
              color: context.accent,
              iconSize: 32,
              icon: r.waiting
                  ? const SizedBox.square(
                      dimension: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : Icon(r.playing ? Icons.pause_circle : Icons.play_circle),
              onPressed: r.toggle,
            ),
            IconButton(
              key: const Key('comicSayOn'),
              tooltip: 'Следующая фраза',
              color: Colors.white,
              icon: const Icon(Icons.skip_next),
              onPressed: () => r.step(1),
            ),
            PopupMenuButton<String>(
              key: const Key('comicSayMore'),
              iconColor: Colors.white,
              onSelected: (x) => switch (x) {
                'voice' => _pickVoice(context),
                'rate' => _pickRate(context),
                'order' => orderHere(context, node),
                _ => r.stop(),
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  key: const Key('comicVoice'),
                  value: 'voice',
                  child: Text(
                    'Голос: ${VoiceStore.info(r.voice)?.name ?? '—'}',
                  ),
                ),
                PopupMenuItem(
                  key: const Key('comicRate'),
                  value: 'rate',
                  child: Text('Скорость: ${rateLabel(r.rate)}'),
                ),
                const PopupMenuItem(
                  key: Key('comicOrder'),
                  value: 'order',
                  child: Text('Порядок фраз на странице'),
                ),
                const PopupMenuItem(
                  key: Key('comicSayStop'),
                  value: 'stop',
                  child: Text('Закончить'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickVoice(BuildContext context) async {
    final app = context.app, r = ComicVoice.instance;
    final store = VoiceStore.instance;
    final to = await _pick(context, 'Голос', [
      for (final x in VoiceStore.voices)
        if (store.have.contains(x.id))
          (x.id, '${x.name} · ${x.about}', r.voice == x.id),
    ]);
    if (to == null) return;
    app.keepView('comicVoice', to);
    r.refresh();
  }

  Future<void> _pickRate(BuildContext context) async {
    final app = context.app, r = ComicVoice.instance;
    final to = await _pick(context, 'Скорость', [
      for (final x in _rates) (x, rateLabel(x), x == r.rate),
    ]);
    if (to == null) return;
    app.keepView('comicRate', to);
    await r.setRate(to);
  }

  static Future<T?> _pick<T>(
    BuildContext context,
    String title,
    List<(T, String, bool)> l,
  ) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(title)),
            for (final (x, name, on) in l)
              ListTile(
                key: Key('pick_$x'),
                title: Text(name),
                trailing: on ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, x),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The order of the phrases of the page that is being read aloud.
Future<void> orderHere(BuildContext context, Node n) async {
  final r = ComicVoice.instance;
  final at = r.now;
  await r.pause();
  if (at == null || !context.mounted) return;
  final c = chaptersOf(n).where((c) => c.id == at.chapter).firstOrNull;
  if (c == null) return;
  if (await orderPage(context, n, c, at.page)) r.refresh();
}

/// Shows in what order the phrases of a page are said and lets it be put
/// right. True: it was changed.
Future<bool> orderPage(
  BuildContext context,
  Node n,
  Chapter c,
  int page,
) async {
  final v = context.vault, s = context.services;
  try {
    final z = await PageZip.open(sealed(v, c.att));
    final e = z.pages()[page];
    final got = await wordsToSay(v, s, n, c, z, e);
    final bytes = await z.read(e);
    if (!context.mounted) return false;
    if (got.words.isEmpty) {
      showSnack(context, 'На этой странице надписей нет');
      return false;
    }
    return await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => _OrderScreen(n, c, bytes, wordsKey(e), got),
          ),
        ) ??
        false;
  } on SayTrouble catch (e) {
    if (context.mounted) showSnack(context, e.text);
  } catch (_) {
    if (context.mounted) showSnack(context, 'Страница не открылась');
  }
  return false;
}

typedef _Got = ({
  List<PageBubble> words,
  String lang,
  bool translated,
  String file,
});

class _OrderScreen extends StatefulWidget {
  final Node node;
  final Chapter chapter;
  final Uint8List bytes;
  final String pageKey;
  final _Got got;
  const _OrderScreen(
    this.node,
    this.chapter,
    this.bytes,
    this.pageKey,
    this.got,
  );

  @override
  State<_OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<_OrderScreen> {
  late List<PageBubble> _l = [...widget.got.words];
  final _size = Completer<Size>();
  bool _changed = false, _busy = false;

  /// Put so by hand: kept whatever way the comic is read.
  bool _hand = false;
  late final Image _image = pictureOf(widget.bytes, fit: BoxFit.contain);

  @override
  void initState() {
    super.initState();
    _image.image
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener((i, _) {
            if (!_size.isCompleted) {
              _size.complete(
                Size(i.image.width.toDouble(), i.image.height.toDouble()),
              );
            }
          }, onError: (_, _) {}),
        );
  }

  Future<void> _done() async {
    final v = context.vault, s = context.services;
    if (_changed) {
      setState(() => _busy = true);
      final now = v.get(widget.node.id);
      final c = now == null
          ? null
          : chaptersOf(now).where((c) => c.id == widget.chapter.id).firstOrNull;
      final w = c == null ? null : await readWords(v, c, widget.got.file);
      if (w != null) {
        w.pages[widget.pageKey] = _l;
        if (_hand) w.setOrder(widget.pageKey, null);
        await saveWords(v, s, now!, c!.id, widget.got.file, w);
        ComicTranslator.of(v).changed();
      }
    }
    if (mounted) Navigator.pop(context, _changed);
  }

  Future<void> _turn(ReadWay way) async {
    final v = context.vault, s = context.services;
    final n = v.get(widget.node.id);
    if (n == null || way == wayOf(v, n)) return;
    setState(() => _busy = true);
    n.data['sayWay'] = way.name;
    await v.save(n, touch: false);
    // Those put right by hand stay; this page is looked at anew.
    final c = chaptersOf(n).firstWhere((c) => c.id == widget.chapter.id);
    final w = await readWords(v, c, widget.got.file);
    if (w != null && !_hand) {
      w
        ..pages[widget.pageKey] = _l
        ..dropOrder(widget.pageKey);
      await saveWords(v, s, n, c.id, widget.got.file, w);
      final at = chaptersOf(n).firstWhere((x) => x.id == c.id);
      final z = await PageZip.open(sealed(v, at.att));
      final e = z.pages().firstWhere((e) => wordsKey(e) == widget.pageKey);
      final got = await wordsToSay(v, s, n, at, z, e);
      if (got.file == widget.got.file) _l = got.words;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _changed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = context.vault.get(widget.node.id) ?? widget.node;
    final way = wayOf(context.vault, n);
    final loud = [
      for (final b in _l)
        if (b.aloud) b,
    ];
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did && !_busy) unawaited(_done());
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Порядок фраз'),
          actions: [
            TextButton(
              key: const Key('orderDone'),
              onPressed: _busy ? null : _done,
              child: const Text('ГОТОВО'),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              flex: 5,
              child: ColoredBox(
                color: Colors.black,
                child: FutureBuilder(
                  future: _size.future,
                  builder: (context, size) => size.data == null
                      ? const SizedBox.expand()
                      : InteractiveViewer(
                          maxScale: 8,
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: size.data!.aspectRatio,
                              child: CustomPaint(
                                foregroundPainter: _Numbers(
                                  loud,
                                  context.accent,
                                ),
                                child: _image,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: SegmentedButton<ReadWay>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ReadWay.right, label: Text('Справа')),
                  ButtonSegment(value: ReadWay.left, label: Text('Слева')),
                  ButtonSegment(value: ReadWay.down, label: Text('Лента')),
                ],
                selected: {way},
                onSelectionChanged: _busy ? null : (x) => _turn(x.first),
              ),
            ),
            Expanded(
              flex: 5,
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                header: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    'Перетащите фразу на её место. Динамик — читать вслух '
                    'или нет. Исправленное запомнится',
                    style: TextStyle(fontSize: 13, color: NColors.textDim),
                  ),
                ),
                itemCount: _l.length,
                onReorderItem: (a, b) => setState(() {
                  _l.insert(b, _l.removeAt(a));
                  _changed = _hand = true;
                }),
                itemBuilder: (context, i) {
                  final b = _l[i];
                  final k = loud.indexOf(b);
                  return ListTile(
                    key: ObjectKey(b),
                    dense: true,
                    leading: SizedBox(
                      width: 24,
                      child: Text(
                        k < 0 ? '—' : '${k + 1}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                    title: Text(
                      (widget.got.translated ? b.out : b.text).replaceAll(
                        '\n',
                        ' ',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: k < 0 ? TextStyle(color: NColors.textDim) : null,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: Key('orderSay_$i'),
                          tooltip: k < 0 ? 'Читать вслух' : 'Не читать',
                          icon: Icon(
                            k < 0 ? Icons.volume_off : Icons.volume_up_outlined,
                          ),
                          onPressed: () => setState(() {
                            b.said = k < 0;
                            _changed = true;
                          }),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                      ],
                    ),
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

class _Numbers extends CustomPainter {
  final List<PageBubble> l;
  final Color accent;
  const _Numbers(this.l, this.accent);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final r = math.max(9.0, w * 0.028);
    for (final (i, b) in l.indexed) {
      final x = b.box;
      canvas.drawRect(
        Rect.fromLTRB(x.l * w, x.t * w, x.r * w, x.b * w),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent,
      );
      final at = Offset(x.l * w, x.t * w);
      canvas.drawCircle(at, r, Paint()..color = accent);
      final t = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: Colors.black,
            fontSize: r * 1.2,
            fontWeight: FontWeight.w700,
            fontFamily: 'Roboto',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, at - Offset(t.width / 2, t.height / 2));
    }
  }

  @override
  bool shouldRepaint(_Numbers o) => true;
}
