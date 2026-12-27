/// «Чтение»: comics and stories by their covers, with what is left of each.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/covers.dart' show coverOf;
import '../../data/models.dart';
import '../../data/shelf.dart';
import '../app_scope.dart';
import '../manga/manga_reader.dart' show readManga;
import '../navigation.dart';
import '../story/reader_screen.dart' show openReader;
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/quiet_builder.dart';
import 'reading_stats_screen.dart';

class ShelfScreen extends StatefulWidget {
  const ShelfScreen({super.key});

  @override
  State<ShelfScreen> createState() => _ShelfScreenState();
}

class _ShelfScreenState extends State<ShelfScreen> {
  final _query = TextEditingController();
  var _state = ShelfState.any;

  static const _kindKey = 'shelf.kind', _orderKey = 'shelf.order';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final app = context.app;
    return QuietBuilder(
      listenable: v,
      builder: (context, _) {
        final order =
            ShelfOrder.values.asNameMap()[app.settings.views[_orderKey]] ??
            ShelfOrder.last;
        final all = shelfOf(v);
        final counts = <ShelfKind, int>{};
        for (final b in all) {
          counts[b.kind] = (counts[b.kind] ?? 0) + 1;
        }
        final kept = ShelfKind.values.asNameMap()[app.settings.views[_kindKey]];
        // The last of its kind may be gone.
        final kind = counts.length > 1 && counts.containsKey(kept)
            ? kept!
            : ShelfKind.all;
        final shown = shelfShown(
          v,
          all,
          kind: kind,
          state: _state,
          order: order,
          query: _query.text,
        );
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: TextField(
              key: const Key('shelfQuery'),
              controller: _query,
              decoration: InputDecoration(
                hintText: 'Поиск в чтении',
                isDense: true,
                filled: true,
                fillColor: NColors.panelLight.withValues(alpha: 0.5),
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => setState(_query.clear),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            actions: [
              IconButton(
                key: const Key('shelfStats'),
                tooltip: 'Сколько прочитано',
                icon: const Icon(Icons.insights),
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => const ReadingStatsScreen()),
                ),
              ),
              PopupMenuButton<ShelfOrder>(
                key: const Key('shelfOrder'),
                tooltip: 'Порядок',
                icon: const Icon(Icons.sort),
                initialValue: order,
                onSelected: (o) => app.keepView(_orderKey, o.name),
                itemBuilder: (_) => [
                  for (final o in ShelfOrder.values)
                    PopupMenuItem(
                      key: Key('shelfOrder_${o.name}'),
                      value: o,
                      child: Text(o.label),
                    ),
                ],
              ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (counts.length > 1)
                SingleChildScrollView(
                  key: const Key('shelfKinds'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      for (final k in ShelfKind.values)
                        if (k == ShelfKind.all || counts.containsKey(k))
                          _Tab(
                            key: Key('shelfKind_${k.name}'),
                            label: k == ShelfKind.all
                                ? k.label
                                : '${k.label} ${counts[k]}',
                            on: k == kind,
                            onTap: () => app.keepView(_kindKey, k.name),
                          ),
                    ],
                  ),
                ),
              if (all.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    children: [
                      for (final (s, label) in const [
                        (ShelfState.any, 'Все'),
                        (ShelfState.reading, 'Читаю'),
                        (ShelfState.fresh, 'Не начато'),
                        (ShelfState.done, 'Прочитано'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: Key('shelf_${s.name}'),
                            showCheckmark: false,
                            label: Text(
                              '$label · '
                              '${shelfShown(v, all, kind: kind, state: s).length}',
                            ),
                            selected: _state == s,
                            onSelected: (_) => setState(() => _state = s),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            all.isEmpty
                                ? 'Здесь появятся книги, рассказы и '
                                      'комиксы с загруженными главами'
                                : 'Ничего не нашлось',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 136,
                              childAspectRatio: 0.52,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                            ),
                        itemCount: shown.length,
                        itemBuilder: (_, i) => _Cover(shown[i]),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Tab extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback onTap;
  const _Tab({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            width: 2.5,
            color: on ? context.accent : Colors.transparent,
          ),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: on ? context.accent : NColors.textDim,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _Cover extends StatelessWidget {
  final ShelfBook book;
  const _Cover(this.book);

  @override
  Widget build(BuildContext context) {
    final n = book.node;
    final cover = coverOf(context.vault, n);
    final picture =
        cover?.att == null || cover!.att!.kind == AttachmentKind.image
        ? cover?.id
        : null;
    return InkWell(
      key: Key('shelfBook_${n.id}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => openNode(context, n),
      onLongPress: () => showItemActions(context, n),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (picture != null)
                    EncryptedImage(attachmentId: picture, cacheWidth: 360)
                  else
                    ColoredBox(
                      color: NColors.panel,
                      child: Icon(
                        book.comic ? Icons.auto_stories : Icons.menu_book,
                        size: 40,
                        color: NColors.textDim,
                      ),
                    ),
                  Positioned(left: 5, top: 5, child: _Count(book)),
                  if (!book.done)
                    Positioned(
                      right: 4,
                      bottom: 7,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.65),
                        shape: const CircleBorder(),
                        child: InkWell(
                          key: Key('shelfPlay_${n.id}'),
                          customBorder: const CircleBorder(),
                          onTap: () => unawaited(
                            book.comic
                                ? readManga(context, n)
                                : openReader(context, n),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(
                              Icons.play_arrow,
                              color: Colors.white,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (book.read > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: book.read / book.all,
                        minHeight: 3,
                        backgroundColor: Colors.black45,
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(13) * 1.2 * 2 + 8,
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                n.displayTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Left to read and all of them; a tick when nothing is left.
class _Count extends StatelessWidget {
  final ShelfBook book;
  const _Count(this.book);

  @override
  Widget build(BuildContext context) {
    Widget box(Color c, Widget child) => Container(
      color: c,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: child,
    );
    const white = TextStyle(
      color: Colors.white,
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      label: book.done
          ? 'прочитано'
          : 'не прочитано ${book.left} из ${book.all}',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (book.done)
              box(
                NColors.ok,
                const Icon(Icons.check, size: 14, color: Colors.black),
              )
            else
              box(
                context.accent,
                Text(
                  '${book.left}',
                  style: white.copyWith(color: Colors.black),
                ),
              ),
            box(const Color(0xCC20262A), Text('${book.all}', style: white)),
          ],
        ),
      ),
    );
  }
}
