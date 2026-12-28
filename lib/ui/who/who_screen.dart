import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/photo_index.dart';
import '../../data/photo_look.dart';
import '../../data/vault.dart';
import '../../services/drawn_net.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage, formatSize;
import '../widgets/gallery_home.dart' show AlbumScreen;
import '../widgets/media_grid.dart' show MediaItem;
import '../widgets/note_multi_picker.dart' show pickNotes;
import 'photo_search.dart';
import 'who_pick.dart';

Future<void> openWho(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const WhoScreen()),
);

/// All marked photos of one.
Future<void> openWhoAlbum(BuildContext context, String who) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) =>
        AlbumScreen(title: context.vault.whoName(who) ?? '', who: who),
  ),
);

/// «Кто на фото»: everyone marked, whom the app thinks it has found, and
/// faces that go together with no name yet.
class WhoScreen extends StatefulWidget {
  const WhoScreen({super.key});

  @override
  State<WhoScreen> createState() => _WhoScreenState();
}

class _WhoScreenState extends State<WhoScreen> {
  PhotoIndex? _index;
  Guesses? _found;
  bool _busy = false, _again = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_index != null) return;
    final v = context.vault;
    _index = PhotoIndex.of(v)..addListener(_guess);
    v.addListener(_guess);
    DrawnStore.instance.addListener(_shown);
    unawaited(DrawnStore.instance.look(context.services));
    unawaited(_guess());
  }

  @override
  void dispose() {
    _index?.removeListener(_guess);
    _index?.vault.removeListener(_guess);
    DrawnStore.instance.removeListener(_shown);
    super.dispose();
  }

  void _shown() {
    if (mounted) setState(() {});
  }

  /// Anew after each change; what was found stays on the screen meanwhile.
  Future<void> _guess() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        final g = await _index!.guesses();
        if (!mounted) return;
        setState(() => _found = g);
        if (_again && _index!.working) {
          // While photos are being looked at there is no hurry.
          await Future<void>.delayed(const Duration(seconds: 3));
          if (!mounted) return;
        }
      } while (_again);
    } finally {
      _busy = false;
    }
  }

  Future<void> _get() async {
    final s = context.services, index = _index!;
    if (await DrawnStore.instance.install(s)) await index.run(s);
  }

  Widget _state() {
    final store = DrawnStore.instance, index = _index!;
    final left = index.left(faces: store.ready);
    final (String text, String? button, VoidCallback? go) = store.loading
        ? ('Скачиваю распознавание. ${store.task!.line}', null, null)
        : index.working
        ? (
            'Смотрю фото: ${index.task!.line}. Можно заниматься другим',
            null,
            null,
          )
        : !store.ready
        ? (
            'Приложение может само находить рисованных персонажей: аниме, '
                'манга, комиксы. Всё считается на телефоне, фото никуда не '
                'уходят. Людей на фотографиях отмечаете вы сами.',
            'СКАЧАТЬ РАСПОЗНАВАНИЕ · ${formatSize(DrawnStore.size)}',
            _get,
          )
        : left > 0
        ? (
            'Не просмотрено фото: $left',
            'ПОСМОТРЕТЬ',
            () => unawaited(index.run(context.services)),
          )
        : ('Все фото просмотрены', null, null);
    final progress = store.loading
        ? store.task!.progress
        : index.working
        ? index.task!.progress
        : null;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(text),
          if (store.loading || index.working) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: progress),
          ],
          if (button != null) ...[
            const SizedBox(height: 10),
            FilledButton(
              key: const Key('whoGo'),
              onPressed: go,
              child: Text(button),
            ),
          ],
        ],
      ),
    );
  }

  /// A group with no name: whose faces, then a name for them.
  Future<void> _name(List<Face> group) async {
    final v = context.vault;
    final r = await Navigator.push<Set<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => TickScreen(
          title: 'Кто это?',
          note:
              'Приложение думает, что тут один персонаж. Снимите лишних '
              'и назовите остальных',
          faces: group,
          button: 'НАЗВАТЬ',
        ),
      ),
    );
    if (r == null || r.isEmpty || !mounted) return;
    final who = await pickOneWho(context);
    if (who == null) return;
    await v.markWho(r, who);
    Toasts.instance.show('${v.whoName(who)}: ${r.length} фото');
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final (guesses, groups) = _found ?? (const [], const []);
    final by = <String, List<(Face, double)>>{};
    for (final (f, who, c) in guesses) {
      (by[who] ??= []).add((f, c));
    }
    final shown = v.whoShown();
    final marked = shown.keys.toList();
    final only = [
      for (final e in by.entries)
        if (!marked.contains(e.key) && v.whoName(e.key) != null) e.key,
    ]..sort((a, b) => by[b]!.length.compareTo(by[a]!.length));
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    Widget row(String id) {
      final n = shown[id]?.length ?? 0;
      final more = by[id]?.length ?? 0;
      return ListTile(
        key: Key('whoRow_${v.whoName(id)}'),
        leading: WhoFace(
          faceOf(v, id, shown[id]) ?? by[id]?.first.$1.file,
          size: 46,
        ),
        title: Text(v.whoName(id)!),
        subtitle: Text(n == 0 ? 'ещё не отмечен' : '$n фото'),
        trailing: more == 0
            ? null
            : TextButton(
                key: Key('whoMore_${v.whoName(id)}'),
                onPressed: () => checkGuesses(context, id, by[id]!),
                child: Text(n == 0 ? 'ПОХОЖИ: $more' : 'ЕЩЁ $more?'),
              ),
        onTap: () => n == 0 && more > 0
            ? checkGuesses(context, id, by[id]!)
            : openWhoAlbum(context, id),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Кто на фото'),
        actions: [
          IconButton(
            key: const Key('whoSearch'),
            tooltip: 'Найти по фото',
            icon: const Icon(Icons.image_search),
            onPressed: () => searchByPhoto(context),
          ),
          if (DrawnStore.instance.ready)
            PopupMenuButton<String>(
              onSelected: (_) async {
                final s = context.services;
                if (await confirm(
                  context,
                  'Удалить распознавание?',
                  message:
                      'Освободится ${formatSize(DrawnStore.size)}. Отметки и '
                      'альбомы останутся, скачать можно снова',
                  ok: 'УДАЛИТЬ',
                  danger: true,
                )) {
                  await DrawnStore.instance.remove(s);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'remove',
                  child: Text('Удалить распознавание'),
                ),
              ],
            ),
        ],
      ),
      body: ListView(
        key: const Key('whoList'),
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _state(),
          if (marked.isNotEmpty)
            ListTile(
              key: const Key('whoGather'),
              leading: const Icon(Icons.photo_album_outlined),
              title: const Text('Собрать альбом'),
              subtitle: const Text('Из одного или нескольких на выбор'),
              onTap: () => gatherAlbum(context),
            ),
          if (marked.isEmpty && only.isEmpty && groups.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'Отметить самому: в галерее выберите одно или много фото и '
                'нажмите «⋮ › Кто на фото»',
                style: TextStyle(color: NColors.textDim),
              ),
            ),
          if (marked.isNotEmpty) head('Отмечены · ${marked.length}'),
          for (final id in marked) row(id),
          if (only.isNotEmpty) head('Похоже, нашлись · ${only.length}'),
          for (final id in only) row(id),
          if (groups.isNotEmpty) head('Кто это? · ${groups.length}'),
          for (final g in groups.take(40))
            InkWell(
              key: Key('whoGroup_${g.first.file}'),
              onTap: () => _name(g),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: Row(
                  children: [
                    for (final f in g.take(4))
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FaceView(f, size: 56),
                      ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${{for (final f in g) f.file}.length} фото',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                    Text('НАЗВАТЬ', style: TextStyle(color: context.accent)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The face itself, cut out of its photo.
class FaceView extends StatelessWidget {
  final Face face;
  final double size;
  const FaceView(this.face, {super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    final b = face.at;
    final w = b.w.clamp(0.02, 1.0), h = b.h.clamp(0.02, 1.0);
    // The photo is laid out so that the face fills the square.
    double at(double from, double part) =>
        part >= 0.999 ? 0 : (from / (1 - part)).clamp(0.0, 1.0) * 2 - 1;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: ClipRect(
            child: Align(
              alignment: Alignment(at(b.l, w), at(b.t, h)),
              widthFactor: w,
              heightFactor: h,
              child: EncryptedImage(
                attachmentId: face.file,
                fit: BoxFit.contain,
                height: 600,
                cacheWidth: 700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «Похоже, тут …»: those ticked are marked, the rest is not offered again.
Future<void> checkGuesses(
  BuildContext context,
  String who,
  List<(Face, double)> list,
) async {
  final v = context.vault;
  final name = v.whoName(who) ?? '';
  final r = await Navigator.push<Set<String>>(
    context,
    MaterialPageRoute(
      builder: (_) => TickScreen(
        title: name,
        note:
            'Похожие лица, самые похожие первыми. Снимите тех, кто не '
            '«$name»: этих больше не предложу',
        faces: [for (final (f, _) in list) f],
        button: 'ОТМЕТИТЬ',
      ),
    ),
  );
  if (r == null) return;
  final not = {
    for (final (f, _) in list)
      if (!r.contains(f.file)) f.file,
  };
  if (not.isNotEmpty) await v.notWho(not, who);
  if (r.isNotEmpty) await v.markWho(r, who);
  Toasts.instance.show(
    '$name: ${r.length} фото',
    action: ToastAction('ОТМЕНИТЬ', () async {
      for (final f in not) {
        v.media.whoNot[f]?.remove(who);
      }
      await v.markWho(r, who, on: false);
    }),
  );
}

/// Faces to look through, all ticked at first. Gives the files left ticked.
class TickScreen extends StatefulWidget {
  final String title, note, button;
  final List<Face> faces;
  const TickScreen({
    super.key,
    required this.title,
    required this.note,
    required this.faces,
    required this.button,
  });

  @override
  State<TickScreen> createState() => _TickScreenState();
}

class _TickScreenState extends State<TickScreen> {
  late final _on = {for (final f in widget.faces) f.file};
  bool _whole = false;

  // The button is at the bottom: messages go to the top meanwhile.
  @override
  void initState() {
    super.initState();
    Toasts.instance.raise(true);
  }

  @override
  void dispose() {
    Toasts.instance.raise(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final faces = [
      for (final f in widget.faces)
        if (seen.add(f.file)) f,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            key: const Key('tickWhole'),
            tooltip: _whole ? 'Только лица' : 'Фото целиком',
            icon: Icon(_whole ? Icons.face : Icons.photo_outlined),
            onPressed: () => setState(() => _whole = !_whole),
          ),
          IconButton(
            key: const Key('tickAll'),
            tooltip: _on.isEmpty ? 'Выбрать все' : 'Снять все',
            icon: Icon(_on.isEmpty ? Icons.select_all : Icons.deselect),
            onPressed: () => setState(
              () => _on.isEmpty
                  ? _on.addAll([for (final f in faces) f.file])
                  : _on.clear(),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Text(widget.note, style: TextStyle(color: NColors.textDim)),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
              ),
              itemCount: faces.length,
              itemBuilder: (_, i) {
                final f = faces[i], on = _on.contains(f.file);
                return GestureDetector(
                  key: Key('tick_${f.file}'),
                  onTap: () =>
                      setState(() => on ? _on.remove(f.file) : _on.add(f.file)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Opacity(
                        opacity: on ? 1 : 0.35,
                        child: _whole
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: EncryptedImage(attachmentId: f.file),
                              )
                            : LayoutBuilder(
                                builder: (_, c) =>
                                    FaceView(f, size: c.maxWidth),
                              ),
                      ),
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Icon(
                          on
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: on ? context.accent : Colors.white,
                          shadows: const [Shadow(blurRadius: 4)],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('tickDone'),
                  onPressed: () => Navigator.pop(context, _on),
                  child: Text(
                    _on.isEmpty
                        ? 'НИ ОДНОГО'
                        : '${widget.button} · ${_on.length}',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Over the photos of [who]: that there may be more of them.
class MoreOfWho extends StatefulWidget {
  final String who;
  const MoreOfWho(this.who, {super.key});

  @override
  State<MoreOfWho> createState() => _MoreOfWhoState();
}

class _MoreOfWhoState extends State<MoreOfWho> {
  Future<Guesses>? _f;
  Vault? _v;

  void _ask() {
    if (mounted) setState(() => _f = PhotoIndex.of(_v!).guesses());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_v != null) return;
    _v = context.vault..addListener(_ask);
    _f = PhotoIndex.of(_v!).guesses();
  }

  @override
  void dispose() {
    _v?.removeListener(_ask);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _f,
    builder: (context, s) {
      final l = [
        for (final (f, who, c)
            in s.data?.$1 ?? const <(Face, String, double)>[])
          if (who == widget.who) (f, c),
      ];
      if (l.isEmpty) return const SizedBox.shrink();
      return ListTile(
        key: const Key('whoMoreHere'),
        leading: FaceView(l.first.$1, size: 40),
        title: Text('Похоже, есть ещё: ${l.length}'),
        trailing: Text('ПОСМОТРЕТЬ', style: TextStyle(color: context.accent)),
        onTap: () => checkGuesses(context, widget.who, l),
      );
    },
  );
}

/// What can be done with one marked: the menu of its album.
Future<void> whoAction(BuildContext context, String what, String who) async {
  final v = context.vault;
  final name = v.whoName(who) ?? '';
  switch (what) {
    case 'gather':
      await gatherAlbum(context, who: [who]);
    case 'open':
      if (v.get(who) case final n?) await openNode(context, n);
    case 'name':
      final t = await promptText(context, 'Имя', initial: name, required: true);
      if (t == null || t.trim().isEmpty) return;
      v.media.whoNames[who] = t.trim();
      await v.saveMedia();
    case 'link':
      final l = await pickNotes(context, v, exclude: '');
      if (l == null || l.isEmpty) return;
      await v.moveWho(who, l.first.id);
      Toasts.instance.show('Отметки перешли к «${l.first.displayTitle}»');
      if (context.mounted) Navigator.pop(context);
    case 'forget':
      if (!await confirm(
        context,
        'Снять все отметки «$name»?',
        message: 'Фото останутся в своих заметках.',
        ok: 'СНЯТЬ',
        danger: true,
      )) {
        return;
      }
      await v.forgetWho(who);
      if (context.mounted) Navigator.pop(context);
  }
}

/// The photos and videos where [who] is marked, the oldest first.
List<MediaItem> whoMedia(Vault v, String who) => [
  for (final it in v.filesShown(v.media.marked([who])))
    if (it.$2.kind != AttachmentKind.audio) it,
];
