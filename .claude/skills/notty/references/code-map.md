# Карта кода Notty

Размеры — строки; большие файлы не читать целиком: `grep -n` по ключу или
русской строке интерфейса, потом `sed -n a,bp`.

## Данные (`lib/data/`)

| Файл | Что там |
|---|---|
| `models.dart` (780) | `Node` (папка или заметка), `data` — поля шаблона, `str()`, `rating`, `searchText`, `titleParts`, `partRanges`, `hasParts`, `hasEpisodes` |
| `vault.dart` (1390) | открытое хранилище: `createNode`, `save`, `move`, `search`, `allNotes()` (только доступное, без закрытых папок!), `isDescendantOrSelf`, `jsonClone` |
| `templates.dart` (1490) | шаблоны (title, character, group, event, technique, location, recipe…), их поля `TemplateField`, `templateSearchText`, `splitTitleNames` |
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
| `screens/bodies/template_body.dart` (1550) | поля шаблона, «Подробнее», `pickTags`, сворачивание описания |
| `widgets/title_header.dart` (1460) | шапка тайтла: постер, статус, жанры, «+ Другое название», оценка; карточка «Смотрю дальше / Просмотрено» (`continueCard`, `_mayStillAir`) |
| `widgets/title_parts_view.dart` (920) | список частей, редактор части |
| `widgets/episode_grid.dart` (1890) | сетка серий, виды частей (по порядку/выходу/типу), `_storyLine` |
| `shikimori_import.dart` (2430) | окно поиска Shikimori (`ShikiSearchDialog`), загрузка `loadShiki`, окно «Заполнить из Shikimori» (`ShikiOptionsDialog`), применение |
| `shiki_list_import.dart` | импорт списка Shikimori |
| `screens/folder_screen.dart` | главная и папки (`folderId == null` — главная), фильтры |
| `screens/search_screen.dart` | поиск + жанры/метки (несколько сразу, AND) |
| `widgets/item_tile.dart` | плитка в списке, `nodeSummary` |
| `widgets/continue_strip.dart` | «Продолжить» на главной |
| `widgets/toasts.dart` | сообщения внизу с «ОТМЕНИТЬ» |
| `theme.dart` | цвета `NColors`, `context.accent` |
| `app_scope.dart` | `context.vault`, `context.app`, `context.services` |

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
