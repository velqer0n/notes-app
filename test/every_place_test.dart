import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/data/ages.dart';
import 'package:notty/data/ink_sheet.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/editor/photo_editor_screen.dart';
import 'package:notty/editor/photo_sets.dart';
import 'package:notty/ui/files/archive_screen.dart';
import 'package:notty/ui/files/table_screen.dart';
import 'package:notty/ui/frames/sort_frames_screen.dart';
import 'package:notty/ui/ink/ink_screen.dart';
import 'package:notty/ui/manga/chapters_screen.dart';
import 'package:notty/ui/manga/comic_check_screen.dart';
import 'package:notty/ui/manga/cuts_screen.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/manga/pages_screen.dart';
import 'package:notty/ui/manga/split_screen.dart';
import 'package:notty/ui/pc_link_screen.dart';
import 'package:notty/ui/save_chapters.dart';
import 'package:notty/ui/screens/board_screen.dart';
import 'package:notty/ui/screens/org_sort_screen.dart';
import 'package:notty/ui/screens/own_templates_screen.dart';
import 'package:notty/ui/screens/picked_screen.dart';
import 'package:notty/ui/screens/place_screen.dart';
import 'package:notty/ui/screens/replace_screen.dart';
import 'package:notty/ui/screens/smart_folder_screen.dart';
import 'package:notty/ui/screens/trash_screen.dart';
import 'package:notty/ui/story/cast_screen.dart';
import 'package:notty/ui/story/quote_card.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/score_screen.dart';
import 'package:notty/ui/video_shrink.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/audio_player.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/note_media.dart';
import 'package:notty/ui/widgets/piece_screen.dart';
import 'package:notty/ui/widgets/sounds_tab.dart';
import 'package:notty/ui/widgets/title_parts_view.dart';
import 'package:notty/ui/widgets/video_view.dart';
import 'package:notty/ui/widgets/world_map.dart';
import 'package:notty/ui/who/photo_search.dart';

import 'every_screen.dart';
import 'helpers.dart';

/// Screens that open out of a note, a file or a chapter: as in
/// every_screen_test.dart.
void main() {
  testWidgets('what opens out of notes and files: nothing breaks', (t) async {
    const long = 'Очень длинное название, которое не влезает в одну строку';
    late Node story, comic, files, folder;
    late Attachment photo, film, sound, table, zip;
    late MediaAlbum album;
    final page = img.encodePng(
      img.fill(
        img.Image(width: 300, height: 420),
        color: img.ColorRgb8(200, 180, 90),
      ),
    );
    await visitAll(
      t,
      prepare: (v, dir) async {
        folder = await v.createFolder(null, 'Книги. $long');
        story = await v.createNode(
          NodeType.note,
          folder.id,
          title: 'Рассказ. $long',
          template: 'story',
        );
        story.sections = [
          for (var i = 0; i < 3; i++)
            Section(
              title: 'Глава $i. $long',
              text: [
                for (var k = 0; k < 12; k++)
                  '— $long, — сказала Аня. Она вышла $k раз.',
              ].join('\n'),
            ),
        ];
        await v.save(story);

        final root = await tempDir();
        for (var c = 1; c < 4; c++) {
          final a = Archive();
          for (var i = 0; i < 3; i++) {
            a.addFile(ArchiveFile('$long $i.png', page.length, page));
          }
          File('${root.path}/Кит $c.zip')
              .writeAsBytesSync(ZipEncoder().encode(a));
        }
        await takeIn(v, (await scanFolder(root))!, null, await tempDir());
        comic = v.everyNote.firstWhere((n) => chaptersOf(n).isNotEmpty);

        files = await v.createNode(NodeType.note, folder.id, title: long);
        File file(String name, List<int> b) =>
            File('${dir.path}/$name')..writeAsBytesSync(b);
        photo = await v.addFileAttachment(
          files,
          file('$long.png', page),
          kind: AttachmentKind.image,
        );
        await v.addFileAttachment(
          files,
          file('b.png', page),
          kind: AttachmentKind.image,
        );
        film = await v.addFileAttachment(
          files,
          file('$long.mp4', [1, 2, 3]),
          kind: AttachmentKind.video,
        );
        sound = await v.addFileAttachment(
          files,
          file('$long.mp3', [1, 2, 3, 4]),
          kind: AttachmentKind.audio,
        );
        table = await v.addFileAttachment(
          files,
          file(
            't.csv',
            'a;$long;c\n1;2;$long\n'.codeUnits.map((x) => x & 127).toList(),
          ),
          kind: AttachmentKind.file,
        );
        final a = Archive()
          ..addFile(ArchiveFile('dir/$long.txt', 3, [65, 66, 67]))
          ..addFile(ArchiveFile('$long.png', page.length, page));
        zip = await v.addFileAttachment(
          files,
          file('z.zip', ZipEncoder().encode(a)),
          kind: AttachmentKind.file,
        );
        album = await v.createAlbum(long);
        await v.setAge([
          for (final n in [comic, files])
            for (final a in n.attachments) a.id,
        ], Age.ordinary);
      },
      (notes) {
        Node of(String id) => notes.firstWhere((n) => n.data['template'] == id);
        final title = of('title');
        final chapter = chaptersOf(comic).first;
        final (one, two) = ((files, photo), (files, files.attachments[1]));
        return {
          'читалка': () => ReaderScreen(nodeId: story.id),
          'роли': () => CastScreen(nodeId: story.id),
          'реплики': () => LinesScreen(nodeId: story.id),
          'звук рассказа': () => ScoreScreen(nodeId: story.id),
          'замена': () => ReplaceScreen(node: story, find: 'Аня'),
          'цитата': () => QuoteCardScreen(
            node: story,
            quote: [for (var i = 0; i < 6; i++) long].join(' '),
            fontFamily: 'Roboto',
          ),
          'части в файл': () => SavePartsScreen(story),
          'комикс': () => MangaReader(nodeId: comic.id, chapterId: chapter.id),
          'главы': () => ChaptersScreen(nodeId: comic.id),
          'главы, выбор': () => ChaptersScreen(nodeId: comic.id, pick: true),
          'страницы': () =>
              PagesScreen(nodeId: comic.id, chapterId: chapter.id),
          'разделить комикс': () => SplitScreen(nodeId: comic.id),
          'разрезы': () => CutsScreen(comic.id, chapter.id),
          'проверка комикса': () => ComicCheckScreen(nodeId: comic.id),
          'фото': () => ImageViewer(
            node: files,
            images: [photo, files.attachments[1]],
            initial: 0,
          ),
          'видео': () => VideoViewer(node: files, videos: [film], initial: 0),
          'звук': () => const AudioPlayerScreen(),
          'файлы заметки': () =>
              NoteMediaScreen(node: files, items: (n) => n.attachments),
          'альбом': () => AlbumScreen(title: long, album: album),
          'альбом заметки': () =>
              AlbumScreen(title: long, items: [one, two, (files, film)]),
          'плейлист': () =>
              PlaylistScreen(title: long, ready: (_) => [(files, sound)]),
          'правка фото': () =>
              PhotoEditorScreen(node: files, attachment: photo),
          'коллаж': () => CollageScreen(items: [one, two]),
          'сжатие': () => ShrinkScreen([one, (files, film)]),
          'по кадрам': () => SortFramesScreen(items: [one, two]),
          'кусок фото': () => PieceScreen(page, title: long, ok: 'ГОТОВО'),
          'поиск по фото': () => PhotoSearchScreen(page),
          'сезон': () => PartScreen(
            title: title,
            index: 0,
            initial: title.titleParts.first,
            canMoveUp: false,
          ),
          'доска': () => BoardScreen(nodeId: of('board').id),
          'карта': () => MapScreen(nodeId: of('map').id),
          'умная папка': () => SmartFolderScreen(nodeId: of('smart').id),
          'по организациям': () => OrgSortScreen(titleId: title.id),
          'выбранные': () =>
              PickedScreen(title: long, ids: [for (final n in notes) n.id]),
          for (final k in ['image', 'video', 'file'])
            'большие $k': () => BigFilesScreen(kind: k),
          'таблица': () => TableScreen(file: table),
          'архив': () => ArchiveScreen(file: zip, node: files),
          'рукопись': () => InkScreen(node: files, sheet: const InkSheet()),
          'связь': () => const PcLinkScreen(),
          'свой шаблон': () => const OwnTemplateEditor(),
          'внутри удалённой': () => TrashPeekScreen(folder: folder),
        };
      },
    );
  });
}
