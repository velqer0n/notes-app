# Блич: ТКВ — персонажи, отряды, техники, бои

Данные переведены вручную с Bleach Fandom wiki (bleach.fandom.com):
`orgs.json`, `characters.json`, `techniques.json`, `events.json`.
Сейчас — 1-я часть (серии 1–13).

Сборка файла для «Загрузить папку из файла» (пароль `1`):

    python3 -I tool/lore/wiki_images.py tool/lore/bleach /tmp/bleach_img
    python3 -I tool/lore/media.py tool/lore/bleach /tmp/bleach_img
    BLEACH_IMG=/tmp/bleach_img flutter test tool/bleach_pack_test.dart
    # → build/Блич_ТКВ.notty

Картинки. `imgs` у записи — её галерея по порядку: кадры серий с вики
(`Ep367….png`, только из ТКВ, скачиваются в `files/` до 1280 px) и
анимации `anim:<имя>` из `anim.json` — отрезки клипов Sakugabooru
(`sakuga:<номер поста>`) и Tenor (ссылка на mp4), нарезанные в
анимированный WebP 540 px, 15 кадров/с (нужны ffmpeg и ImageMagick).
Нет ключа `imgs` — берётся картинка страницы вики (`wiki`); `[]` —
без картинки (у Блют Артерие нет кадра из ТКВ). У трёх Tenor-анимаций
(`zanka_e`, `zanka_w`, `question`) вшиты английские субтитры.

Поля. Персонаж: `text`, `story` → История, `nature` → Характер,
`powers` → Способности, `look` → Внешность. Техника: `look` →
Описание, `weak` → Слабости, `uses` → Где применялось. Бой: `format`,
`how` («Как прошёл» — легко/тяжело/добивание и т. п.), `text` → Ход
событий, `result` → Итог.

При загрузке файл сам находит тайтл «Блич» (Shikimori a269 или по
имени), кладёт папки рядом с ним, дополняет совпавших персонажей и не
дублирует то, что уже загружалось (у каждой записи свой `lid`).
Новая часть — дописать записи в JSON с новыми `id` и собрать заново.
