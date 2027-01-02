/// The pages of comics a character is marked on, in a row.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_looks.dart' show FoundPage;
import '../../data/page_who.dart';
import '../app_scope.dart';
import '../manga/found_page.dart';
import '../theme.dart';
import '../widgets/picture_file.dart';

class WhoPages extends StatelessWidget {
  final String who;
  const WhoPages(this.who, {super.key});

  @override
  Widget build(BuildContext context) {
    final l = pagesWith(context.vault, who);
    if (l.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('whoPages'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(
            'На страницах комиксов: ${l.length}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        SizedBox(
          height: 222,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: l.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) => _One(
              l[i].$1,
              l[i].$2,
              key: ValueKey('whoPage_${l[i].$1.id}_${l[i].$2.key}'),
            ),
          ),
        ),
      ],
    );
  }
}

class _One extends StatefulWidget {
  final Node comic;
  final PageWho at;
  const _One(this.comic, this.at, {super.key});

  @override
  State<_One> createState() => _OneState();
}

class _OneState extends State<_One> {
  FoundPage? _f;
  var _looked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_looked) return;
    _looked = true;
    unawaited(() async {
      final f = await openPageWho(context.vault, widget.comic, widget.at);
      if (mounted) setState(() => _f = f);
      if (f == null && mounted) setState(() => _gone = true);
    }());
  }

  var _gone = false;

  @override
  Widget build(BuildContext context) {
    final f = _f;
    final c =
        f?.chapter ??
        chaptersOf(widget.comic)
            .where((c) => c.id == widget.at.chapter)
            .firstOrNull;
    return SizedBox(
      width: 120,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: f == null
            ? null
            : () => unawaited(
                Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => FoundPageScreen(f)),
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 120,
                height: 160,
                color: NColors.panel,
                child: f != null
                    ? pictureOf(
                        f.bytes,
                        cacheWidth: 360,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined),
                      )
                    : _gone
                    ? Center(
                        child: Text(
                          'Этой страницы на телефоне нет',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.comic.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${c == null ? '' : '${c.label}, '}'
              'стр. ${(f?.page ?? widget.at.page) + 1}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
