# Карта кода Notty

Размеры — строки; большие файлы не читать целиком: `grep -n` по ключу или
русской строке интерфейса, потом `sed -n a,bp`.

## Данные (`lib/data/`)

| Файл | Что там |
|---|---|
| `models.dart` (780) | `Node` (папка или заметка), `data` — поля шаблона, `str()`, `rating`, `searchText`, `titleParts`, `partRanges`, `hasParts`, `hasEpisodes` |
| `vault.dart` (1390) | открытое хранилище: `createNode`, `save`, `move`, `search`, `allNotes()` (только доступное, без закрытых папок!), `isDescendantOrSelf`, `jsonClone` |
| `vault_store.dart` | файлы хранилища; длинная заметка (`isLong`) пишется в изоляте, а без перемен в `sections` — только `nodes/<id>.top` (список частей менять через `n.sections = …`, не на месте) |
| `copy_parts.dart` | части копии (фото, видео, звук, файлы, главы); выбор — `ui/copy_choice.dart` |
| `backup_check.dart` | `checkBackup` — проверка копии, `checkFiles` — всех файлов на телефоне |
| `templates.dart` (1490) | шаблоны (title, character, group, event, technique, location, recipe…), их поля `TemplateField`, `templateSearchText`, `splitTitleNames`; `addWords` — текст извне в видимое поле записи |
| `title_parts.dart` (700) | части тайтла `TitlePart` (сезон/фильм/OVA/том), `applyParts` (перенумерует просмотренное!), `partLabel`, `settleExtras`, `extraParts`, `partsToStop`/`finishHere`/`unfinish`, `stoppedWhere`, `isRead` |
| `episodes.dart` (920) | просмотр: `markWatched`/`unmarkWatched`/`setProgress`/`advanceProgress`, `nextEpisode`, `watchedTotal`, `refreshDone` (статус), `allDone`, `optionalEpisodes` (пропуски ∪ допы), пересмотры `startRewatch`, дневник, онгоинг `setAiring`, филлеры |
| `title_faces.dart` | вид тайтла: аниме / манга-ранобэ / фильм-сериал / книга / игра; `isMovie` |
| `shikimori.dart` (1030) | API Shikimori: зеркала, поиск, детали, роли, франшиза `parseShikiFranchise` + `shikiApartIds`, персонажи, разбор описаний |
| `anilist.dart` | AniList (анкеты персонажей) |
| `search_query.dart` | разбор поиска «персонаж кагуя», «фильм 2019», «оценка 9+» |
| `settings.dart` | `AppSettings` (неизменяемый, copyWith/toJson/fromJson) |
| `stats.dart`, `period_stats.dart`, `year_summary.dart` | статистика, «Итоги года» |
| `events.dart`, `orgs.dart`, `relations.dart`, `family.dart`, `graph.dart` | битвы/события, организации, связи, деревья, граф |
| `character.dart`, `char_facts.dart`, `profile.dart` | персонаж: цитаты, факты из текста, «Анкета» |
| `releases.dart` | выход серий, напоминания |

## Экран (`lib/ui/`)

| Файл | Что там |
|---|---|
| `navigation.dart` | `openNode`, `leaveGone` (уйти с экрана удалённого), `showItemActions` (долгое нажатие: «+1», в папку…) |
| `screens/editor_screen.dart` (1750) | оболочка заметки: верхняя панель, заголовок (`titleField`, `_splitTitle`), автосохранение, порядок блоков тайтла |
| `story/story_view.dart` | «Рассказ» в заметке: части, тома, порядок (данные — `lib/data/story.dart`: части = `sections`) |
| `story/reader_screen.dart`, `story_page.dart`, `reader_look.dart` | чтение: экран, раскладка на страницы и прокрутка от абзаца, вид |
| `widgets/focus_observer.dart` | клавиатура не всплывает при возврате с другого экрана |
| `data/shelf.dart`, `screens/shelf_screen.dart` | «Чтение» в меню: разделы Манга…Рассказы (по «Что это»/типу), состояние, порядок |
| `data/reading_log.dart`, `screens/reading_stats_screen.dart`, `widgets/reading_line.dart` | время чтения (`v.log.read`: день → заметка → секунды), «Сколько прочитано»; часы и заряд, кнопки громкости, `ReadClock` |
| `story/story_recall.dart`, `data/story_names.dart`, `story/quote_card.dart` | «Что было перед этим», «Все картинки», «Кто это» (только до места чтения), цитата картинкой |
| `data/manga_split.dart`, `manga/split_screen.dart` | вынос глав в свои заметки: `countFromOne`, `makeOwnComic`; дни глав — `chapterDays` |
| `story/mark_kinds.dart` | цвета выделения с названиями (`views['mark.kinds']`) |
| `story/book_pictures.dart`, `story/story_header.dart` | замена картинок книги на лучшие с возвратом; шапка рассказа. Свой вид книги — `data['look']` |
| `data/page_fix.dart`, `manga/better_pages_screen.dart`, `pages_screen.dart`, `page_info.dart` | проверка и замена страниц комикса, сведения о странице. `MangaLook.shown` — что рисовать («Оригинал» = `plain`) |
| `story/story_add.dart`, `data/book_reader.dart` | рассказ из файла, ссылки, «Поделиться», повторы; разбор fb2/epub/docx/html и чистка |
| `story/writer_screen.dart`, `story_sheets.dart`, `story_import.dart` | единый экран добавления и письма (ряд частей, вставка, предложения); оглавление, поиск, выделение; .txt и заметка → рассказ |
| `save_chapters.dart`, `data/epub_write.dart` | «Скачать» главы: комикс — .cbz по одной или .zip (`saveChapters`); книга — экран выбора частей, epub/txt/pdf (`openSaveParts`, `saveParts`); запись .epub |
| `manga/file_to_comic.dart` | архив-вложение → комикс (`fileToComic`), кнопки под файлом (`ComicFileButtons`, `isComicFile`) |
| `manga/comic_cover.dart` | постер комиксам без него: `coverComics` при входе и после фоновой работы |
| `widgets/attachments_view.dart` | вложения; `AttachmentBar` — ряд снизу, `WritingBars` — ряды над клавиатурой |
| `screens/bodies/template_body.dart` (1550) | поля шаблона, «Подробнее», `pickTags`, сворачивание описания |
| `widgets/title_header.dart` (1460) | шапка тайтла: постер, статус, жанры, «+ Другое название», оценка; карточка «Смотрю дальше / Просмотрено» (`continueCard`, `_mayStillAir`) |
| `poster_clean.dart` | постеры, которые больше нигде не стоят, и копии одной картинки → корзина фото; уборка при входе и после фоновых загрузок |
| `widgets/phone_buttons.dart` | весь экран над кнопками телефона (в корне, `main.dart`); экран, который прячет их касанием, — `AbovePhoneButtons.lieUnder` |
| `widgets/quiet_builder.dart` | `QuietBuilder` вместо `ListenableBuilder` для хранилища: закрытый экран не перерисовывается; `PartBuilder` — строка следит только за своей частью |
| `widgets/photo_gallery.dart` | лента фото карточки; `changeMainPhoto`, `makeMainPhoto` — главное фото из уже добавленных |
| `phone_gallery.dart` | выбор фото и видео телефона со всеми альбомами (Android: `PhoneGallery.kt`), выбор свайпом `_follow`, сразу с альбомов — `pickMedia(albums: true)`; подключается в `main.dart`. Видео до добавления — `widgets/phone_video.dart` |
| `media_add.dart` | добавление фото, видео, файлов: очередь в фоне (`MediaAdder`), повторы, качество видео, лист «Добавить», подпись |
| `widgets/note_media.dart` | экран вложений заметки: вкладки, выделение, порядок, перенос |
| `widgets/gallery_home.dart`, `media_grid.dart`, `media_gallery.dart`, `similar_media.dart` | «Галерея»: вкладки, альбомы, корзина, «Похожие» |
| `who/who_screen.dart`, `who_pick.dart`, `photo_search.dart` | «Кто на фото»: список, проверка галочками, отметки, альбом из нескольких; поиск по фото. Данные: отметки в `data/media_library.dart` (`who`, `whoNot`, `whoNames`), виды лиц и кадров — `data/photo_index.dart` (photos.bin), счёт — `data/photo_look.dart`, сети — `services/drawn_net.dart` |
| `screens/board_screen.dart` | «Доска» (шаблон `board`, данные `data/board.dart` в `data['board']`) |
| `ink/ink_screen.dart`, `ink_paint.dart` | лист от руки; данные `data/ink_sheet.dart` лежат внутри самого PNG |
| `part_lock.dart` | `Locked`/`Locked.icon` с `Needs` — серое и замок у действий, которым нужна часть; `voiceReady` — вопрос о голосе |
| `parts.dart`, `screens/parts_screen.dart` | скачиваемые части: `partReady` предлагает и ждёт, список в настройках |
| `widgets/now_playing.dart`, `sounds_tab.dart`, `audio_player.dart` | звук: очередь и воспроизведение (`NowPlaying`), «Звуки» и плейлисты, полный плеер; шторка — `services/audio_handler.dart` |
| `widgets/title_parts_view.dart` (920) | список частей, редактор части |
| `widgets/episode_grid.dart` (1890) | сетка серий, виды частей (по порядку/выходу/типу), `_storyLine` |
| `shikimori_import.dart` (2430) | окно поиска Shikimori (`ShikiSearchDialog`), загрузка `loadShiki`, окно «Заполнить из Shikimori» (`ShikiOptionsDialog`), применение |
| `shiki_list_import.dart` | импорт списка Shikimori |
| `screens/folder_screen.dart` | главная и папки (`folderId == null` — главная), фильтры |
| `screens/search_screen.dart` | поиск, фильтр, «#теги», последние фильтры |
| `filter/filter_bar.dart` | кнопки фильтра и их листы (поиск, папка); отбор, счётчики, порядок, история — `lib/data/note_filter.dart` (`NoteFilter`, `FilterPool`, `keepFilter`, `splitTags`), тесты `note_filter_test`, `search_marks_test` |
| `widgets/item_tile.dart` | плитка в списке, `nodeSummary` |
| `widgets/continue_strip.dart` | «Продолжить» на главной; `homeOff` в `data` — убрано вручную (`all` или место, на котором убрали) |
| `widgets/toasts.dart` | сообщения внизу с «ОТМЕНИТЬ» |
| `widgets/selection_bar.dart` | панель выделенных записей: папка и списки меню |
| `widgets/keep_typed.dart` | `KeepTyped` вокруг окна с полями: спросить перед потерей; `texts` — вернуть после блокировки (`dialogs/unsaved.dart`) |
| `widgets/month_pager.dart` | `MonthPager`, `DaySwipe` — месяцы пальцем и год, для обоих календарей |
| `widgets/look_pages.dart` | `LookPages`: ещё не взятые фото во весь экран, с увеличением и галочкой |
| `theme.dart` | цвета `NColors`, `context.accent` |
| `app_scope.dart` | `context.vault`, `context.app`, `context.services` |

## Редакторы (`lib/editor/`)

| Файл | Что там |
|---|---|
| `photo_edit.dart` | что сделано с фото (`PhotoEdit`, `Look`, `Layer`), геометрия, кривые, `healSpots` |
| `photo_paint.dart` + `shaders/photo.frag` | `PhotoRenderer`: рисует предпросмотр и готовый файл одним и тем же кодом |
| `figure_cut.dart` | вырезание нейросетью MobileSAM (`models/cut`, скачивается: `services/extra_part.dart`): обводка и касания; проверка на настоящих картинках — `tool/figure_check_test.dart` |
| `smart_cut.dart` | маска `CutMask`; вырезание по цветам (`smartCut`), если сеть не запустилась |
| `photo_editor_screen.dart` | экран, `editPhoto`, `revertPhoto`, черновики; обрезка: `_refit`/`_fitted` держат рамку во весь экран, `_keepBox` двигает фото под ней; углы `PhotoEdit.quad` (`_quadOn`), поля `field`, точный размер `exact` |
| `photo_sets.dart` | коллаж, один фильтр на несколько фото, `withPhotoFile` |
| `sound_edit.dart` | что сделано со звуком: куски `Piece`, поверх `Over`; всё в сэмплах 48 кГц |
| `sound_dsp.dart` | сам звук потоком: `Mixer`, скорость/высота, шум, эквалайзер, `takeIn` |
| `sound_engine.dart` | то же в изоляте: `prepareSound`, `renderSound`, `SoundMixer` (на лету) |
| `sound_store.dart`, `sound_editor_screen.dart` | распаковка и проигрывание, экран `editSound`, `revertFile` |
| `video_edit.dart` | что сделано с видео: `Clip`, `Caption`, `coversOf` (всё, что поверх кадров); время — в сэмплах 48 кГц |
| `video_paint.dart` + `shaders/video.frag` | цвета таблицей и рисование: предпросмотр = готовый файл |
| `video_store.dart` | распаковка, обратный ход, `VideoMaker` (сборка через `VideoTools.kt`, Media3) |
| `video_stage.dart`, `video_editor_screen.dart`, `video_pick.dart`, `gif.dart` | показ, экран `editVideo`/`joinMedia`, выбор файлов, GIF |
| `edit_session.dart` | отмена, черновик, сохранение — общее для звука и видео |
| `editor_widgets.dart` | общее для всех редакторов: `askSave`, `askLeave`, `ValueSlider` (ввод числа нажатием, `steps` — шаги −/+), цвета |

Файл после правки: `Attachment.orig` — оригинал рядом, `was` — чья это правка;
всё это в `vault.dart`: `addEdited`, `replaceEdited`, `revertEdited`, `readEdit`.
Сохранение видео на настоящем Android — `integration_test/video_test.dart`
(эмулятор, workflow «Phone check»). Снимки экрана редактора — `scripts/editor_shots_test.dart`.

## Ключи `data` тайтла

`template`='title', `kind` (Аниме, Манга, Ранобэ, Фильм…), `status`
(В процессе, Завершено, Брошено, Отложено, Жду продолжения, Хочу посмотреть,
Может быть), `year`, `genres`, `aliases` (другие названия), `rating`,
`progress` (просмотрено 1..N подряд), `eps` (отметки серий: оценка, эмоции,
«видел»), `tparts` (части: `TitlePart.toJson`), `views` (пересмотры),
`stoppedAt`/`stoppedParts` («Хватит — закончить здесь»), `shiki` (id на
Shikimori), `photoId` (постер), `textFolded`, `tradition`.

Части `TitlePart`: id, name, kind ('Сезон', 'Фильм', 'OVA / спешл',
'Другое', 'Том'…), count, year, rating, soon (анонс), skip («не смотрю»),
extraSet (доп или нет; по умолчанию доп = OVA/спешл/Другое), rewatches.

## Манга и папка с телефона

- `lib/data/page_zip.dart` — zip/cbz без распаковки, читается прямо из зашифрованного вложения; `lib/data/manga.dart` — главы тайтла (`data['chapters']`, место `mangaAt`), счёт прочитанного идёт в общий прогресс через `markChapters`.
- `lib/ui/video_shrink.dart` — сжатие видео из заметок (`openShrink`, `VideoShrinker`, `ShrinkTurn` — по одному), `lib/services/mp4_info.dart` — размер и длина без расшифровки; `sideFor/smallSize` в `media_add.dart`
- `lib/data/shrink_plan.dart` + `lib/ui/folder_shrink.dart` — сжатие папки: дерево, оценка (`photoGuess`, `worthIt`), сама работа — `VideoShrinker` (`smallerPhoto`). Тест `folder_shrink_test`
- `lib/ui/compare/` + `lib/data/picture_diff.dart` — сравнение двух файлов: `openCompare`, `compareNotes`, `compareWith`, слова — `compare_words.dart`. Тест `compare_files_test`
- `lib/ui/files/apk_sheet.dart` — карточка .apk (Kotlin `ApkFiles`); `isWordsFile` в `guest_screen.dart`
- `lib/data/move_in.dart` — перенос файла по частям (`MoveIn.run/pending/done`, запись в `moving/`), `dropEmptied`; очередь — `MediaAdder.resume`, `AddJob.move`
- Вход: `VaultStore.readAll` открывает заметки пачками через `FileCrypt.many` (Kotlin `SmallBlobs`)
- `lib/data/phone_folder.dart` — просмотр папки телефона и копирование (`scanFolder` → `takeIn`); что уже взято — `data['phone']` у папки. Названия и серии — `seriesOf`, `splitSeries`, `nameChapters`. Обозреватель с галочками — `lib/ui/manga/file_browser.dart` (`BrowseSource`: телефон и папка «С компьютера» — `lib/ui/pc_files_screen.dart`). PDF-комикс: `lookAtPdf`, `pdfToPages`, `lib/ui/pdf/pdf_comic.dart`.
  Догрузка в готовую заметку — `takeIn(title:)`, экран `PhoneFolderScreen(titleId:)`, вход `addChapters`; переименование — `renameChapters`. Файл главы, у которой номер выдуман, узнаёт `_madeUp`.
- `lib/ui/loved.dart` — защита избранного: `lovedIn` / `lovedFiles` (что пропадёт), `confirmLoved` (вопрос со списком), `pickAllBut` / `pickNext` («выбрать все» без него). Новое место удаления спрашивает через `confirmLoved`.
- `lib/data/manga_archive.dart` — главы в файл и обратно.
- `lib/ui/manga/` — читалка, список глав, вид, архив, экран папки. Файлы глав лежат во вложениях заметки, но из списков вложений скрыты (`chapterFiles`).
- `lib/data/pdf_pages.dart` — PDF из зашифрованного файла, сборка из фото и страниц, место чтения (`data['pdf'][id вложения]`); `lib/ui/pdf/` — читалка, страницы, сканер.
- `lib/data/speech_text.dart`, `lib/services/speech_store.dart`, `lib/ui/speech.dart` — голос в текст (модель скачивается).

- Связь с компьютером: `lib/services/pc_link.dart` (сервер, код, куски), `pc_page.dart` (страница браузера), `lib/ui/pc_link_screen.dart`; папка присланного `lib/ui/pc_files_screen.dart`; тесты `pc_link_test.dart`, `pc_link_widget_test.dart`, `file_choice_test.dart`.
- Подпись и водяной знак: `lib/data/ink.dart` (чернила из фото, углы, толщина, ластик), `pdf_stamp.dart` (вставка в страницу через pdfium), экраны `lib/ui/pdf/sign_screen.dart`, `sign_make.dart`, `sign_parts.dart`; подписи — `signs.bin`; тесты `sign_test`, `sign_widget_test`
- ЭЦП: шаблон `ecp`, `lib/data/key_file.dart` (разбор PKCS#12 и сертификата), `lib/ui/widgets/key_view.dart`; тест `key_file_test` (ключи `test/data/keys.json` сделаны для теста)
- Продолжение загрузки набора: `lib/data/pack_resume.dart` (журнал в `<vault>/pack_resume`), им пользуется `importFolder`.
- Превью видео: `VideoStills` в `lib/ui/widgets/video_view.dart` — кадр 480 px и длительность, зашифрованы в `<vault>/stills` (в копии не входят); видео распаковывается только по нажатию. Очередь: по две, сначала плитки на экране (`of`), потом остальные в альбоме (`fill` из `MediaGrid`); хватает первых 8 МБ, если оглавление mp4 в начале, иначе весь файл. При загрузке набора кадр берётся сразу (`importFolder(onFile:)`).
- Альбом (`AlbumScreen`): порядок готовых альбомов — `views['sortVideo'/'sortHeavy'/'sortEpisode'/'sortAlbum'/'lovedSort']` и то же с `Back`; вид списком — `views['albumList']`; поиск — `mediaMatches`.
- Файлы шифруются в потоках телефона: `FileCrypt.kt` ↔ `services/phone_crypt.dart` (`Cipher.files`); в тестах и если телефон не смог — тем же форматом в `core/crypto.dart`. Меняешь формат — меняй оба.
- Вложенная сетка или список (`shrinkWrap`) — всегда с `padding: EdgeInsets.zero`: иначе сама добавит пустоту под кнопки телефона.
- Лист снизу (`showModalBottomSheet`) — всегда `isScrollControlled: true, useSafeArea: true` и прокрутка внутри: иначе он не выше 9/16 экрана, а остальное молча срезается (следит `sounds_test.dart`). Полоску сверху, чтобы закрыть касанием, оставляет `widgets/sheet_room.dart`.
- Полосы внизу (загрузка, озвучка, плеер): `aboveBar` и `typing` в `widgets/now_playing.dart` — новая полоса обязана ими пользоваться, иначе второй пустой отступ.
- Длинная книга в озвучке: `_beginSoon` → `_widen` в `services/read_aloud.dart` (сначала текущая глава, потом вся книга).
- Древо одного человека: `layoutTree(focus:, kin:)` в `data/family.dart`; добавленную родню показывает `_reveal` в `tree_screen.dart`.
- Разделение глав: `lib/data/manga_split.dart` (`comicsIn` — что написано в файлах: ComicInfo.xml, папка; `moveChapters` с отменой), экран `lib/ui/manga/split_screen.dart`. Читалка держит окно под вырезом камеры (`underCutout`), иначе страница прыгает при скрытии полос.
- Просмотр без сохранения: «гость» — заметка только в памяти (`addGuest`/`keepGuest`/`dropGuest` в `vault.dart`, её файлы записаны в `<vault>/guests` и убираются при входе), экран `lib/ui/files/guest_screen.dart`; из других приложений приходит через `OpenActivity.kt`.
- Архивы: `lib/data/boxes.dart` (`Box`, `unboxer` для папки телефона) ↔ `ArchiveTools.kt` (libarchive); zip в тестах — `PageZip`. Экран `lib/ui/files/archive_screen.dart`. Имена из архива никогда не становятся путями.
- Таблицы — `lib/data/table_file.dart`, экран `lib/ui/files/table_screen.dart`; субтитры видео — `lib/data/subtitles.dart` (`data['subs'][id видео]`), лист `lib/ui/files/subtitles_sheet.dart`. Тесты `files_read_test`, `files_widget_test`.
- Журнал и недавнее: `lib/data/day_log.dart` (`logChange` после `vault.remember`, `undoChange` возвращает только нетронутые с тех пор поля, `addRecent`, `isSecret` — папки под паролем нигде не показываются), файл `<vault>/log.bin`; экраны `day_log_screen`, `recent_screen`. `undoToast` пишет в журнал сам.
- «Разобрать» — `lib/data/tidy.dart` + `tidy_screen`; одинаковые файлы — `similar_media.dart` + `Vault.putBestInstead`; разные комиксы до загрузки — `comicsApart` в `manga_split.dart`. Тесты `tidy_test`, `tidy_widget_test`.
- Главная по блокам — `lib/ui/home_blocks.dart` (`views['homeBlocks']`; «Продолжить» и «Сегодня выходит» держатся ещё и своих старых переключателей), `NodeGrid.before/after`. Меню с «Ещё» — `lib/ui/menus.dart` (`splitMenu`; новая строка меню добавляется и туда), в тестах `tapInMenu`. Автопрокрутка — `_tick` в `manga_reader`, миниатюры — `page_thumbs.dart` + `OpenChapter.thumb`. Тест `menus_home_test`.
- Обложки в списках — `lib/data/covers.dart` (`coverOf`, `folderCovers`, `data['cover']`, `views['noteCovers'|'folderCovers']`; большие фото уменьшаются один раз в `stills`), рисует `CoverIcon`. Тест `covers_test`. Ввод времени цифрами — `lib/editor/time_pad.dart`. Полоска плеера прячется, только пока плеер или плитка звука правда на экране (`TickerMode`).
- Окно ввода: `promptText(check:)` — ошибка в самом окне, оно не закрывается; новый пароль дважды — `askNewPassword`. Имена сравнивать `naturalCompare` («2» раньше «10»).
- Щипок колонок и запрет взмахов при выборе — `lib/ui/widgets/pinch.dart` (`PinchColumns`, `SwipeHold`; его слушают `WithDrawer`, `drawer_swipe.dart`, вкладки галереи). Колёсики времени и кнопка с разгоном — `lib/editor/time_pad.dart` (`askTime`, `HoldButton`). Кадр видео — `VideoTools.frame` (телефон, затем Media3 `FrameExtractor`).
- Форматы книг — части `book_reader.dart`: `book_mobi.dart` (MOBI/KF8, HUFF), `book_office.dart` (odt, odp, pptx, ppt; коробка старых файлов — `ole.dart`). Картинки, которых телефон не рисует, — `odd_pictures.dart` (`drawOdd`, внутри `Vault.readAttachment`, хранится в `shownFile`; сам файл — `exportAttachment`), точки TIFF/PSD — `plain_pixels.dart` (пакет `image` читает сжатые TIFF неверно). XAPK/APKS — `app_box.dart` ↔ `AppInstall.kt`. Проверочные файлы — `test/formats`, тесты `formats_test`, `formats_widget_test`. Время входа — `AppState.entry`.
- Лента страниц — `PageStrip` в `manga/page_thumbs.dart` (`views['mangaStrip']`); страница в редакторе — `editPage` (`photo_editor_screen.dart`) + `replacePage` (`page_fix.dart`).
- Маленькие копии фото — `data/small_pictures.dart` (`stills/<id>.small.bin`, показывает `EncryptedImage`), память картинок по весу — `WeighedCache` (`vault.dart`); индексы ссылок и поиска читают запись один раз (`_gistOf`, `_hayOf`): запись, изменённую мимо `save`, провожать `notifyListeners()`. Журнал задержек — `services/slow_log.dart`, новый экран добавить в `_names`. Скорость на 5000 записях — `test/big_vault_test.dart`.
- Блоки: `BlockKind` в `lib/data/models.dart` (новый вид — ещё `Block.words`, `isBlank`, `pdf_export.dart`), экран — `widgets/blocks_view.dart` и `block_kinds.dart`. В обычной заметке они лежат в безымянном разделе `Node.flow`; разделы с именами — `namedSections` (не `sections`: иначе потеряются блоки).
- Вид текста: `lib/data/marks.dart` (знаки в самом тексте, действуют только при `data['marks']`), `Node.readText` — без знаков (для показа и поиска), поле — `widgets/marked_field.dart` (`MarkedField`, `StyleBar`, `WritingAt.last` — куда встанет блок).
- Длинный текст записи: `lib/ui/widgets/long_text.dart` (`LongText`, `piecesOfLong`): от `longTextFrom` знаков куски, каждый своё поле, следующие — по прокрутке. Большой список файлов: `AttachmentsView.filesMax`.
- Замена: `lib/data/replace.dart`, `screens/replace_screen.dart`. Папка: `lib/data/folder_rules.dart` (`data['fresh']`, применяет `Vault.createNode`). Недавние поиски — в `DayLog`, не в настройках: те не зашифрованы.
- Части больших файлов: `lib/data/parts.dart` (раздача по частям `dealOut`, метка части в конце zip `PartMark`, куски `cutPiece`/`PieceSet`), `lib/data/pack_parts.dart` (`.notty`: `PackInside`, `joinPack`, `PackWaiting` — каких частей ждёт папка), `lib/data/page_zip.dart` (zip64, потоковая запись), видео — `VideoParts.kt`. Экраны в `lib/ui/parts/`: `split_source.dart` (что внутри и план), `split_screen.dart`, `pick_inside.dart`, `join_flow.dart`, `made_file.dart`. Готовое лежит сутки в `made_parts` (`exported_packs.dart`).
- Отметки в файле папки: `lib/data/pack_marks.dart` (`marksToSend`, `takeMarks`); вопросы — `_askShut`, `_askMarks` в `folder_pack_ui.dart`.
- Автор от папки при добавлении и перемещении: `takeGiven`, `giveMoved` в `common_data.dart`.
- Куда ляжет папка из файла: `packPlace` в `lib/data/folder_pack.dart`, вопрос — `_whereTo` в `folder_pack_ui.dart`.
- Одинаковые файлы: `SimilarScreen(only: ids)` / `openSimilar` в `lib/ui/widgets/similar_media.dart` (строка меню `same`).
- Меню открытой папки (⋮) — тот же `showItemActions(inside: true)`; строки, полезные и папке, и заметке, держать в обоих меню (`test/same_in_menus_test.dart`).
- Выгрузка нескольких: `exportSeveralFlow` (`folder_pack_ui.dart`), `sharePdfOfSeveral` (`pdf_export.dart`), вопрос `askTogether`; папку под паролем сперва открывает `ensureFolderOpen`.
- Одна заметка в файл: тот же `exportFolder`, корень — сама заметка (`packOut` в `showItemActions`, кроме умных папок).
- Открыть файл другим приложением и установщик: `OpenFile.kt` (`openFile` в MainActivity). Зависший запуск: `startIs` из `main.dart`, сторож `lookAtStart` в MainActivity, экран `StartTrouble`; проверка на эмуляторе — `tool/again.sh`.
- Экран, чья заметка или папка пропала: `GonePage` (`lib/ui/widgets/gone_page.dart`), никогда не пустой `Scaffold`.
- Вариации: `lib/data/variants.dart` (`framesOf` — кадры, `storiesOf` — кадры в сюжеты, `fieldsAlike` — тот же рисунок, хоть половина закрыта, `pagesOf` — страницы комикса, `changesOf`/`findChanges` — места отличий, `samePicture` — копия ли, `findSpots` — крошечные отличия в полном размере), хранение `PictureFrame` в `media_library.dart`, экраны `lib/ui/frames/`. Тест `variants_test` (таблица случаев).
- Автор и общие поля: `lib/data/author_of.dart` (`authorHere`, `authoredKind`), `lib/data/common_data.dart` (`giveCommon`, `givenBy`, `fillFromFolders`; у папки `data['give']`), экран `lib/ui/screens/common_data_screen.dart`. Тест `author_of_test`.
- Фото с сайта: `lib/data/web_photos.dart` (`collectScript` — скрипт в странице, `WebGathering` — порядок, `biggerOf` — полный размер), `lib/data/web_ways.dart` (`mayLead` — что открыть без вопроса, `WebWish` — о чём спросить), `lib/services/web_page.dart` (`WebPage` — браузер внутри, `fetchAsBrowser`), экраны и загрузка `lib/ui/web/`, что уже взято — `node.data['web']`. Тест `web_photos_test`; скрипт проверять живой страницей через Playwright.
- Границы главы на странице: `chapterOn` в `web_chapters.dart` по тому, что говорит сценарий (`lists`, `under`, `said` в `PageLook`); фото, проскочившие мимо подгрузки, сценарий посещает заново (`S.back`). Выбор пальцем — `ui/widgets/slide_pick.dart` (`SlidePick`, `SlideTile`). Тест `web_slide_test`.
- Следующие главы: сценарий говорит, где они (`ahead()` → `PageAhead`), идёт `_onward` в `web_photos_screen.dart`. Список глав сайта — `lib/data/web_list.dart` (`WebChapterLists`), названия с самих страниц — `lib/services/chapter_names.dart`, листание «Страница 1 / 5» — `pager()`/`turner()` в сценарии `web_photos.dart`, «Скачать комикс целиком» — `_takeWhole`. Список по 30 глав на страницу листает `_wholeList` (`listInDataScript`, `listTurnScript`). Показанное пользователем (касание, выбор в списке, +1 в адресе, список глав) — `lib/data/web_taught.dart`, правило сайта в `settings.webNext`. Прерванное: `lib/data/web_left.dart` (`node.data['webLeft']`), предложение после входа — `ui/web/web_rest.dart`. Отмеченное, но не начатое: `lib/data/web_ready.dart` (`settings.webReady`), открывает `resumeReady`. Комикс этого сайта — `comicFrom`.
- Неполные главы: сценарий (`holes` — пустые места под страницы, `listed` — полный список в самой странице, `S.push/S.slow` — ждать до `said`), `withListed`/`cameFrom` в `web_chapters.dart`, `Chapter.lack`, дополнение старой главы — `_join` в `web_chapters_load.dart`.
- Та же глава: `chapterKey` (адрес), `data/chapter_twins.dart` (`twinOf`, `sameChapters`, `dropSame` по crc страниц). Список страниц без полных адресов — `named()` в `web_photos.dart`. Свёрнутое окно сайта — `_fold/_unfold/_mini` в `web_photos_screen.dart` (один экран с GlobalKey переезжает в Overlay).
- «Взять текст» с сайта: разбор `data/book_page.dart` (`readTale`, `bookOfTale`, `pageTextScript`), выбор частей `ui/web/web_text.dart`, ход работы `_takeText` в `web_photos_screen.dart`.
- Статья в заметку: разбор `data/web_article.dart` (`readArticle`, рецепт из ld+json — `WebRecipe`), окно и запись `ui/web/web_article_ui.dart`, ход работы `_takeArticle`. Тест `web_article_test`.
- Описание манги с сайта: `data/web_about.dart` (`aboutScript`, `WebAbout`), выбор в `ui/web/web_where.dart` (`webTakes`), запись `putAbout`.
- Избранные сайты: `ui/web/web_sites.dart` (`WebSites`, `starSite`, `views[webSites]`). Почему сайт читается не так: `pageBuildScript` (меню «сохранить устройство страницы»)
- Вкладки браузера: `_tabs`/`_now`/`_newTab`/`_showTabs`/`_waits` в `web_photos_screen.dart`, не больше `webTabsMost`; запертые приложением — `KeptWeb`.
- Очередь с сайтов: `BackgroundWork.webQueue`, `webTurn` (сразу `webAtOnce`), `rest` — ждёт пользователя; экран «Загрузки» — `WorkScreen` в `ui/widgets/work_bar.dart`. Размер и место — `_left`/`_room` в `web_chapters_load.dart`.
- Проверка новых глав по расписанию: `data/web_watch.dart` (`node.data['webWatch']`, `due`, `watchReminders`), окно и сама проверка `ui/web/web_watch.dart` (`WebWatcher`, раз в минуту при открытом приложении), обход сайтов `SiteLook` и увиденное `SeenNews` в `web_news_screen.dart`. Тест `web_watch_test`.
- «Сведения» выделенных файлов: `ui/widgets/media_facts.dart` (`showMediaFacts`, `showPhoneFacts`); одного — `showFileFacts` в `attachments_view.dart`, страницы — `manga/page_info.dart`.
- Слова: `data/word_book.dart` (`assets/dict/en.txt.gz`), `data/phrases.dart`, `data/sqlite_read.dart` (Anki), `ui/words/*`; готовые наборы — `sets/` в репозитории. Уборка папки: `data/folder_clean.dart` (по одному — `ui/clean_pick.dart`), `ui/folder_clean.dart`, отметка `freed` в `pack_update.dart`.
- «Новые главы»: `ui/web/web_news_screen.dart` (страница работает под списком), сравнение — `newChapters`, `listAbove` в `web_chapters.dart`.
- Кто на страницах комикса: `lib/data/page_who.dart` (`node.data['pageWho']`, страница узнаётся по содержимому — `pageKey`), `markPagesFor` в `ui/who/who_pick.dart`, ряд в карточке — `ui/who/who_pages.dart`. Тест `page_who_test`.
- Оценка автора: `MakerLine`, `MakerOfFolder` в `ui/screens/makers_screen.dart`; отбор — `Range.maker` в `note_filter.dart`.
- Главы с сайта: `lib/data/web_chapters.dart` (`webChapter` — номер из слов, `chapterLinks`, `chapterPages`, `samePart`), `sniffScript`/`PageSniff` — что за страница, `ui/web/web_chapters_load.dart` (`WebChaptersRun` — в фоне), `web_where.dart` (`askWebPlace` — куда, `isComicNote`), обход страниц — `_through` в `web_photos_screen.dart`; `WebPage.take` — взять из самой страницы (blob, отказ приложению), `hold/leave` — страница живёт, пока из неё берут. Тест `web_chapters_test`. Фото заметки → глава: `photosOfNoteToChapter` в `note_media.dart`, лента — `photo_tape.dart`.
- Файлы с сайта: `lib/data/web_files.dart` (`WebFile`, имена, `filesOnPage`, `alikePages`, `alreadyHere`), в `web_photos.dart` `_items` — общий разбор страницы, `areaScript` — «Участок», `WebGathering.cut`; `web_page.dart` `saveAsBrowser` — докачка, `_isFile` — «Скачать» на странице; `ui/web/web_files_load.dart` (`loadWebFiles`, `WebFilesDone`), `web_files_screen.dart`; скачанное ждёт в `PcLink.adopt` (папка «С сайтов»). Тесты `web_files_test`, на эмуляторе `integration_test/web_files_test` (workflow phone, `only=web_files`).
- Подпись комикса из файла: `lib/data/comic_info.dart` (`readComicInfo`, `comicInfoIn`), применяется в `scanFolder`/`takeIn` (`phone_folder.dart`) и `editAboutOf` (`comic_about.dart`). Тест `comic_info_test`.
- Папки авторов при добавлении комиксов: `authorShelves` в `phone_folder.dart` (кто и куда), переключатель — `_authors` в `phone_folder_screen.dart`; `ofOthers` — одно название, разные авторы. Тест `comic_name_test`.
- Переводы одного комикса: `joinTranslations`, `FoundGroup.joinLanguage/nameByLanguage/parts` в `phone_folder.dart`. Тест `comic_words_test`.
- Фото заметок, ставшие страницами комикса: `lib/ui/manga/photo_twins.dart` (`photoTwins`, `lookForPhotoTwins`, `PhotoTwinsScreen`). Перевод, добавленный позже, — `_translated`, `_byOtherName`, `_oneWork` в `phone_folder.dart`. Тесты `photo_twins_test`, `comic_words_test`.
- Переводчик: `lib/services/light_translator.dart` (скрытая страница `assets/translate/` в `LightPage.kt`, все её адреса отвечает приложение; один язык = один worker, его закрытие возвращает память; `LightPart` — файлы направлений, `unpackWay`), `lib/data/translate_text.dart` (язык по буквам, строки, история), `lib/ui/screens/translator_screen.dart`. Тест `translate_test`, на Android — `integration_test/translate_test.dart`.
- Имена галерей «сайт-номер - [Автор] …»: `isGalleryName` в `comic_name.dart`.
- Интернет: всё идёт через `lib/services/net_gate.dart` (`GatedHttp` ставится в `main`, журнал сайтов в `net.bin`, настройка `offline`); встроенный браузер спрашивает его в `web_page.dart`. Новый способ выйти в сеть мимо `HttpClient` обязан звать `NetGate.ask`. Экран — `net_screen.dart`, тест `net_gate_test`.
- Чтение страниц: `lib/data/page_text.dart` (строки, облачка), `lib/services/text_eyes.dart` (PP-OCR, `readPage`), модели `models/ocr`. Язык страницы — `inRussian` по буквам, каких нет в латинице (тест `page_language_test`).
- Перевод страниц: `lib/data/page_words.dart` (надписи страницы, место под текст, замены `node.data['wordFixes']`), `lib/services/comic_words.dart` (`ComicTranslator` в фоне, `Chapter.words` = язык → файл), `lib/ui/manga/words_paint.dart` (рисует поверх), `page_words_screen.dart` (правка), `comic_words_ui.dart` (меню; показ — `node.data['wordsLang']`). Фото из переводчика и галереи — `lib/ui/photo_translate.dart` (`PhotosJob`).
- Сборники разных авторов: `manyAuthors`, `asCollection` (`comic_name.dart`), `collectionsOf` (`author_of.dart`), строка «В сборниках» — `lib/ui/manga/in_collections.dart`. Тест `collections_test`.
- Целый комикс из неполных файлов: `lib/data/whole_comic.dart` (`wholeOrder`, порядок по общим страницам), `lib/services/whole_comic_maker.dart` (`makeWhole`). Тест `whole_comic_test`.
- Начала глав в одном файле: `lib/data/chapter_cuts.dart` (надписи, имена, списки, нумерация), `lib/services/chapter_finder.dart` (`ChapterFinder` читает в фоне, `cutChapter`, `joinChapters`), экран `lib/ui/manga/cuts_screen.dart`.
- Где искать по порядку и сохранённые поиски: `lib/data/search_places.dart` (хранятся в `DayLog`), лист `lib/ui/search_places_ui.dart`.
- Очередь тяжёлой работы: `BackgroundWork.turn/move/queue` — звать `await work.turn(t)` перед каждым куском. Похожие на имеющиеся: `lib/ui/alike_added.dart`. Последние папки: `lastFolders`/`keepFolder` в `day_log.dart`. Язык по тексту: `langsFor`. Кто перевёл главу: `Chapter.by`, название — `wordsTitle`.
- Оставленное на середине: `lib/data/left_off.dart` (ряд — `continue_strip.dart`). Свои кнопки заметки: `quickLines` в `menus.dart`. Перевод выделенного текста: `TranslateActivity.kt` (языки и подготовка текста — копия правил `translate_text.dart`: менять вместе).
- Перевод голосом: `translator_screen.dart` (`_speakIn`), иностранная речь — `SpeechStore.others` (признаки `foreignFeatures`, нормы `assets/say/hear.txt`, выбор лучшей буквы — сетью `assets/say/best.onnx`), вслух — `lib/services/say_text.dart`. Стрелка вверх — `lib/ui/widgets/up_button.dart`.
- Умный переводчик: `lib/services/smart_translator.dart` (`SmartPart.small` — новый, `talk` — разговорный, спрашивается по строке с тремя предыдущими (`talkSystem`/`talkPrompt`), `yandex` — только en→ru, голым текстом (`yandexPrompt`), `instance` — прежний большой, предлагается лишь тем, у кого скачан (`offered`), `by` — по выбору; llamadart, GGUF; что из него берётся в сборку — `hooks.user_defines` в `pubspec.yaml`), вопрос и разбор ответа — `smartPrompt`/`smartAnswer` в `translate_text.dart`, выбор — `lib/ui/smart_choice.dart` (`smartOn`, `translatorReady`). Кто перевёл страницу — `ChapterWords.smart`.
- Имена в переводах: `lib/data/name_book.dart` (`fixesFor`; у заметки и папки `data['wordFixes']`, у автора — `DayLog.names`), экран `ui/names_sheet.dart`, тест `name_book_test`.
- Порядок фраз: `lib/data/page_order.dart` (кадры по пустым полосам, затем пузыри), `inOrder`/`wayOf` в `services/comic_words.dart`, `ChapterWords.ordered` — страницы, где порядок уже такой; тест `page_order_test`.
- Теги файлов: `lib/data/media_tags.dart`, `editFileTags` в `ui/navigation.dart`; место в файле: `lib/data/file_place.dart`; описание папки: `ui/widgets/folder_about.dart`; тест `same_everywhere_test`, `file_place_test`.
- Комикс вслух и порядок фраз: `services/comic_voice.dart`, `ui/manga/comic_voice_ui.dart`; порядок в `data/page_order.dart`, ключ `ordered` в файле слов
- Разрезанные кадры манхвы: `data/strip_scenes.dart` (строки страницы, где кончаются кадры, план), `services/strip_maker.dart` (`recutChapter`, `SceneMaker` в фоне, `wholeScene` для «Кадр целиком», `scenesAuto`), экран `ui/manga/scenes_screen.dart`. Новая обрезка — глава-дубль с `Chapter.of` (id прежней), данные в `node.data['scenesTry']`: `makeTry`/`acceptTry`/`dropTry`; правка мест — `ui/manga/seam_screen.dart`. По кадрам — `sceneStep` и `MangaLook.frames`; лучшие кадры — `sceneWorth`, `ui/manga/best_frames.dart`.
- AVIF (сжатые сайтом втрое серые страницы раскладывает `squeezed/spread` в `Avif.kt`; 10 бит телефон читает зелёным): `core/avif.dart` (`drawable` перед каждым разбором картинки), `Avif.kt`, `PictureFile`. Движется ли картинка — `core/moving.dart`.
- Новые главы сами: `services/comic_auto.dart` (`wordsAuto`); очередь на зарядку/ночь: `WorkWait` в `services/background_work.dart`
- Слова комиксов в поиске: `services/comic_search.dart`; перевод на страницах в файл: `services/burn_words.dart`, вход `ui/save_chapters.dart`
- Перевод рассказов и субтитров: `services/text_translate.dart` (`trBy` у оригинала, `trOf` у перевода и его частей, `trUp` — сколько строк готово), окно `ui/story/translate_story.dart`
- Разбивка без заголовков: `data/book_cut.dart`, `askCut` в `ui/story/story_import.dart`
- «Проверить новое на сайте»: `checkSite` в `ui/web/web_photos_screen.dart`; папки автора: `authorFolders` в `data/author_of.dart`
- Удаление файлов из нескольких заметок: `ui/shared_delete.dart` (`SharedFiles`, `askDelete`, `askShared`); много сразу — `Vault.trashAttachments`/`restoreAll`.
- Дата файла: `lib/data/file_date.dart` (`madeAtOf`, `madeInside`, `madeInName`), хранится в `Attachment.madeAt`; при скачивании `dateFor` в `attachments_view.dart`, на Android `redate` в `MainActivity.kt`; проверка на эмуляторе `integration_test/save_date_test.dart`.
- Возраст (обычное/16+/18+): `lib/data/ages.dart` (правила, метки, что скрыто), `age_states.dart` (отбор и подписи), `vault.ages/isClosed/everyNote` (экраны спрашивают `isClosed`, работа с данными берёт `everyNote`), сети `lib/services/age_net.dart`, очередь `age_check.dart`, экраны `lib/ui/ages/`; проверка выбранных заметок и папок — `AgeCheck.inside` и `markAgeOfNotes`; тесты `ages_test`, `ages_widget_test`, поддельная сеть `test/age_fakes.dart`.
- Подпись сайта в углу страниц: `lib/data/page_stamp.dart` (найти, закрыть или вычесть), показ в `manga_page.dart` (`seekStamp`, `findCover`), настройка `clean` в `manga_look.dart`.
- Поиск страницы по куску: `lib/data/page_find.dart` (сличение), `page_looks.dart` (маленькие копии страниц, `looks/<файл главы>.bin`, зашифрованы), экран `who/photo_search.dart`, рамка `widgets/piece_screen.dart`, тест `page_find_test`. Поиск сам просматривает страницы (`PageLooks.run(rank:)`, `fresh`), читалка — прочитанные главы (`lookAt`).
- Главы строками: `lib/data/chapter_rows.dart` (тома, десятки, что свёрнуто), `lib/ui/widgets/chapter_rows_card.dart`; кружки и меню — в `episode_grid.dart` (`_rows`, `_nameMenu`). Тест `chapter_rows_test`.
- Сколько глав вышло: `lib/data/chapters_out.dart` (MangaUpdates, `data['out']`), вопросы — `lib/ui/chapters_out.dart`, строка в `episode_grid.dart` (`_outLine`).
- Пролог, экстра, глава 0: `lib/data/extra_chapters.dart` (`data['xeps']`), кружки — `widgets/extra_chapters_row.dart`; «4.5» — `between`. Цветная версия под тем же номером — `isColoured`, `chapterLike` в `manga.dart`; после оценки — `ui/rated.dart`.
- Оценка студии/автора: `lib/data/makers.dart` (`makersIn`, `sortMakers`), экраны `screens/makers_screen.dart`.
- Оценка 11: `Node.shownRating` (показ, порядок, поиск), `Node.rating` — не больше 10 для средних; звёзды `StarBar(top:)`.
- Фото в готовую главу: `openPages(add:, photos:)` в `manga/pages_screen.dart`, выбор фото заметки — `manga/pick_photos.dart`, из выбранных фото — `_intoChapter` в `make_comic.dart`.
- Порядок фото, страниц, глав: сетка `widgets/move_grid.dart` (`OrderGrid`, `MoveTile`, `askPlace`), главы — `manga/chapters_order.dart` (`data['chOrder']`, `orderChapters`).
- Одно окно на одно нажатие: `ui/one_window.dart` (`OneWindow`, `LateTaps`). Папки в поиске: `ui/filter/found_folders.dart`. Оригиналы PDF: `data/pdf_originals.dart`.
- Случайный пользователь: `test/random_user_test.dart` (`SEEDS=17 STEPS=60`, `WAY=1` печатает путь); заметки для него — `fillNotebook` в `test/every_screen.dart`.
