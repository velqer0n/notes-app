# Блич: ТКВ — персонажи, отряды, техники, бои

Данные переведены вручную с Bleach Fandom wiki (bleach.fandom.com):
`orgs.json`, `characters.json`, `techniques.json`, `events.json`.
Сейчас — 1-я часть (серии 1–13).

Сборка файла для «Загрузить папку из файла» (пароль `1`):

    python3 -I tool/lore/wiki_images.py tool/lore/bleach /tmp/bleach_img
    BLEACH_IMG=/tmp/bleach_img flutter test tool/bleach_pack_test.dart
    # → build/Блич_ТКВ.notty

При загрузке файл сам находит тайтл «Блич» (Shikimori a269 или по
имени), кладёт папки рядом с ним, дополняет совпавших персонажей и не
дублирует то, что уже загружалось (у каждой записи свой `lid`).
Новая часть — дописать записи в JSON с новыми `id` и собрать заново.
