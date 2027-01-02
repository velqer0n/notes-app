import 'package:material_ui/material_ui.dart';

import '../../data/page_find.dart' show surePage;
import '../../data/page_looks.dart';
import 'manga_reader.dart';
import '../widgets/picture_file.dart';

/// «Кит · Глава 3, стр. 5».
String foundLine(FoundPage f) => '${f.chapter.label}, стр. ${f.page + 1}';

/// Pages of comics that show what was looked for, in a row.
class FoundPages extends StatelessWidget {
  final List<FoundPage> pages;
  const FoundPages(this.pages, {super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 236,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: pages.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (context, i) {
        final f = pages[i];
        return SizedBox(
          width: 120,
          child: InkWell(
            key: Key('foundPage_$i'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => FoundPageScreen(f)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: pictureOf(
                    f.bytes,
                    width: 120,
                    height: 160,
                    cacheWidth: 360,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  f.comic.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  f.sure < surePage
                      ? '${foundLine(f)} · возможно'
                      : foundLine(f),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// The page itself. The place where the comic was left is not touched until
/// it is opened in the reader.
class FoundPageScreen extends StatelessWidget {
  final FoundPage found;
  const FoundPageScreen(this.found, {super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          found.comic.displayTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          foundLine(found),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
    body: InteractiveViewer(
      maxScale: 6,
      child: SizedBox.expand(
        child: pictureOf(found.bytes, fit: BoxFit.contain),
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton(
          key: const Key('foundRead'),
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => MangaReader(
                nodeId: found.comic.id,
                chapterId: found.chapter.id,
                page: found.page,
              ),
            ),
          ),
          child: const Text('ЧИТАТЬ С ЭТОГО МЕСТА'),
        ),
      ),
    ),
  );
}
