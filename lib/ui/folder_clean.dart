import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/folder_clean.dart';
import '../data/models.dart';
import '../data/pack_update.dart' show markFreed;
import '../data/story.dart' show manyWord;
import 'app_scope.dart';
import 'clean_pick.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show EncryptedImage, formatSize;
import 'widgets/item_icon.dart';

/// «Освободить место»: everything but the favourites out of a folder.
Future<void> openFolderClean(BuildContext context, List<String> ids) async {
  final plan = cleanPlan(context.vault, ids);
  if (plan.isEmpty) {
    showSnack(
      context,
      plan.shut > 0
          ? 'Папка закрыта паролем: сначала откройте её'
          : 'Внутри нет фото, видео и звука',
    );
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => FolderCleanScreen(ids)),
  );
}

class FolderCleanScreen extends StatefulWidget {
  final List<String> ids;
  const FolderCleanScreen(this.ids, {super.key});

  @override
  State<FolderCleanScreen> createState() => _FolderCleanScreenState();
}

class _FolderCleanScreenState extends State<FolderCleanScreen> {
  CleanPlan? _plan;
  final _kinds = {...cleanKinds};

  /// Files that stay, chosen by hand.
  final _keep = <String>{};
  bool _covers = true, _comics = false, _busy = false;

  bool get _atOnce => context.vault.settings.views['cleanAtOnce'] == true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _plan ??= cleanPlan(context.vault, widget.ids);
  }

  List<CleanFile> _of(CleanBranch b) => [
    for (final f in b.files)
      if (_kinds.contains(f.$2.kind)) f,
  ];

  /// What may go, the ones kept by hand too.
  List<CleanFile> get _may {
    final p = _plan!;
    return [
      for (final b in p.branches) ..._of(b),
      if (!_covers)
        for (final f in p.covers)
          if (_kinds.contains(f.$2.kind)) f,
      if (_comics) ...p.comics,
    ];
  }

  List<CleanFile> get _go => [
    for (final f in _may)
      if (!_keep.contains(f.$2.id)) f,
  ];

  /// One by one: of [b], or of everything.
  Future<void> _pick([CleanBranch? b]) async {
    final v = context.vault;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CleanPickScreen(
          title: b?.node.displayTitle ?? 'Что уйдёт',
          keep: _keep,
          list: () {
            // Loved or thrown out meanwhile.
            final p = _plan = cleanPlan(v, widget.ids);
            if (b == null) return _may;
            return [
              for (final x in p.branches)
                if (x.node.id == b.node.id) ..._of(x),
            ];
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _clean() async {
    final go = _go, v = context.vault, now = _atOnce;
    final bytes = _frees(go);
    if (!await confirm(
      context,
      'Убрать ${go.length} ${manyWord(go.length, 'файл', 'файла', 'файлов')}?',
      message:
          'Заметки, тексты, оценки и связи останутся. '
          '${now ? 'Файлы удалятся насовсем, вернуть их будет нельзя.' : 'Файлы лягут в корзину, оттуда их можно вернуть.'}',
      ok: now ? 'УДАЛИТЬ НАСОВСЕМ' : 'В КОРЗИНУ',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final had = {...v.media.trash};
    // Known apart from what was thrown out: a pack may bring it back.
    final of = <Node, List<Attachment>>{};
    for (final (n, a) in go) {
      (of[n] ??= []).add(a);
    }
    of.forEach(markFreed);
    await v.trashAttachments(go, touch: false);
    final gone = [
      for (final t in v.media.trash)
        if (!had.contains(t)) t,
    ];
    if (now) await v.purgeMedia(gone);
    if (!mounted) return;
    Navigator.pop(context);
    Toasts.instance.show(
      now
          ? 'Освобождено ${formatSize(bytes)}'
          : 'В корзине ${formatSize(bytes)}: место освободится, когда она '
                'очистится',
      action: now
          ? null
          : ToastAction('ВЕРНУТЬ', () {
              if (!v.isDisposed) {
                unawaited(
                  v.restoreAll([
                    for (final t in gone)
                      if (v.media.trash.contains(t)) t,
                  ]),
                );
              }
            }),
    );
  }

  int _frees(List<CleanFile> go) {
    final p = _plan!;
    return cleanBytes(go, {
      ...p.elsewhere,
      for (final f in p.loved) f.$2.id,
      if (_covers)
        for (final f in p.covers) f.$2.id,
    });
  }

  Widget _head(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Text(
      t,
      style: TextStyle(
        color: context.accent,
        fontWeight: FontWeight.w600,
        fontSize: 15,
      ),
    ),
  );

  Widget _stays(List<CleanFile> l) => SizedBox(
    height: 76,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: l.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (_, i) => ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 76,
          child: l[i].$2.kind == AttachmentKind.image
              ? EncryptedImage(attachmentId: l[i].$2.id, cacheWidth: 160)
              : ColoredBox(
                  color: NColors.panelLight,
                  child: Icon(
                    l[i].$2.kind == AttachmentKind.video
                        ? Icons.movie_outlined
                        : Icons.music_note,
                  ),
                ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = _plan!;
    final may = _may, go = _go;
    final kept = {
      for (final f in may)
        if (_keep.contains(f.$2.id)) f.$2.id,
    }.length;
    final all = [for (final b in p.branches) ...b.files];
    final bytes = _frees(go);
    final apart = {
      for (final f in go)
        if (p.elsewhere.contains(f.$2.id)) f.$2.id,
    }.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Освободить место')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                key: const Key('cleanAtOnce'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Сразу насовсем'),
                subtitle: Text(
                  _atOnce
                      ? 'Место освободится сразу, вернуть будет нельзя'
                      : 'Сначала в корзину: место освободится, когда она '
                            'очистится',
                ),
                value: _atOnce,
                onChanged: (x) {
                  context.app.keepView('cleanAtOnce', x);
                  setState(() {});
                },
              ),
              FilledButton(
                key: const Key('cleanGo'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed: go.isEmpty || _busy
                    ? null
                    : () => unawaited(_clean()),
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        go.isEmpty
                            ? 'Убирать нечего'
                            : 'Убрать ${go.length} · ${formatSize(bytes)}',
                      ),
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              'Уйдут фото, видео и звук, кроме избранного. Сами заметки, '
              'тексты, оценки и связи останутся.',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
          _head(
            p.loved.isEmpty
                ? 'Избранного внутри нет'
                : 'Останется избранное · ${p.loved.length}',
          ),
          if (p.loved.isNotEmpty)
            _stays(p.loved)
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Чтобы что-то осталось, отметьте сердечком фото и видео или '
                'добавьте в избранное всю заметку либо папку',
                style: TextStyle(color: NColors.textDim),
              ),
            ),
          if (p.covers.isNotEmpty)
            SwitchListTile(
              key: const Key('cleanCovers'),
              title: const Text('Оставить обложки и портреты'),
              subtitle: Text(
                '${p.covers.length} · ${formatSize(cleanBytes(p.covers))}',
              ),
              value: _covers,
              onChanged: (x) => setState(() => _covers = x),
            ),
          if (p.comics.isNotEmpty)
            SwitchListTile(
              key: const Key('cleanComics'),
              title: const Text('Убрать и главы комиксов'),
              subtitle: Text(
                '${p.comics.length} · ${formatSize(cleanBytes(p.comics))}',
              ),
              value: _comics,
              onChanged: (x) => setState(() => _comics = x),
            ),
          _head('Что убрать'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                for (final (k, name) in const [
                  (AttachmentKind.image, 'Фото'),
                  (AttachmentKind.video, 'Видео'),
                  (AttachmentKind.audio, 'Звук'),
                ])
                  if (all.where((f) => f.$2.kind == k).toList() case final l
                      when l.isNotEmpty)
                    FilterChip(
                      key: Key('cleanKind_${k.name}'),
                      label: Text('$name · ${formatSize(cleanBytes(l))}'),
                      selected: _kinds.contains(k),
                      onSelected: (x) =>
                          setState(() => x ? _kinds.add(k) : _kinds.remove(k)),
                    ),
              ],
            ),
          ),
          if (may.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: OutlinedButton.icon(
                key: const Key('cleanLook'),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(
                  kept == 0
                      ? 'Посмотреть и выбрать по одному'
                      : 'Выбрать по одному · оставлено $kept',
                ),
                onPressed: () => unawaited(_pick()),
              ),
            ),
          for (final b in p.branches)
            if (_of(b) case final l when l.isNotEmpty) _branch(b, l),
          if (apart > 0)
            _note('Есть и в других местах: $apart. Там они останутся'),
          if (p.shut > 0)
            _note('Закрытое паролем или по возрасту не трогаю: ${p.shut}'),
          _note(
            'Если это был загруженный набор, сохраните его файл. Загрузите '
            'его ещё раз, и приложение спросит, вернуть ли убранное',
          ),
        ],
      ),
    );
  }

  /// A tap shows what is in it, the box takes it whole.
  Widget _branch(CleanBranch b, List<CleanFile> l) {
    final go = [
      for (final f in l)
        if (!_keep.contains(f.$2.id)) f,
    ];
    final part = go.isNotEmpty && go.length < l.length;
    return ListTile(
      key: Key('clean_${b.node.id}'),
      leading: Icon(
        b.node.isFolder ? Icons.folder_outlined : templateIcon(b.node),
        color: NColors.textDim,
      ),
      title: Text(
        b.node.displayTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        part
            ? '${go.length} из ${l.length} · ${formatSize(cleanBytes(go))}'
            : '${l.length} · ${formatSize(cleanBytes(l))}',
      ),
      trailing: Checkbox(
        key: Key('cleanBox_${b.node.id}'),
        tristate: true,
        value: go.isEmpty ? false : (part ? null : true),
        onChanged: (_) => setState(() {
          final ids = [for (final f in l) f.$2.id];
          go.length == l.length ? _keep.addAll(ids) : _keep.removeAll(ids);
        }),
      ),
      onTap: () => unawaited(_pick(b)),
    );
  }

  Widget _note(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Text(t, style: TextStyle(color: NColors.textDim, fontSize: 13)),
  );
}
