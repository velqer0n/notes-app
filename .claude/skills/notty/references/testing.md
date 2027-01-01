# Тесты Notty

`test/fakes.dart`: `startApp(tester)` → `(AppState, FakeServices)`,
`setupVault(tester)`, `io(tester, () async {...})` — всё, что пишет в
хранилище (createNode/save), `pumpIo(tester)` — дать отработать вводу-выводу,
`pumpUntil(tester, finder)`. `FakeServices.web[url] = json` — ответы сети
(Shikimori, AniList); ключ — ровно тот URL, что строит код
(`shikiSearchUrl`, `shikiFranchiseUrl`, `shikiAnimesUrl(ids)` — зависит от
набора id!).

## Заготовка виджет-теста тайтла

```dart
testWidgets('…', (tester) async {
  final (app, _) = await startApp(tester);
  await setupVault(tester);
  final t = await io(tester, () async {
    final t = await app.vault.createNode(NodeType.note, null,
        title: 'SAO', template: 'title');
    t.data['kind'] = 'Аниме';
    applyParts(t, [TitlePart(count: 12), TitlePart(kind: 'OVA / спешл', count: 1)]);
    markWatched(t, 1, 12, day: '2026-01-01');
    await app.vault.save(t);
    return t;
  });
  await tester.pumpAndSettle();
  unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
  await pumpIo(tester);
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('continueCard')), findsOneWidget);
});
```

## Почему тест висит / падает странно

- `await openNode(...)` — висит до закрытия экрана. Только `unawaited`.
- `'!timersPending'` в конце — осталась загрузка (персонажи Shikimori,
  тосты): перед концом теста `for (5×) { await pumpIo(tester); await tester.pump(const Duration(seconds: 1)); }`.
- Элемент ниже экрана: увеличить окно `tester.view.physicalSize = Size(1080, 6000)`
  + `addTearDown(tester.view.resetPhysicalSize)`, или `scrollUntilVisible`.
- Главная — тоже `FolderScreen`: искать по `folderId`.
- Тест на старое (неверное) поведение — обновить ожидание и сказать об этом
  пользователю, не подгонять код под старый тест.
- Полный набор ≈ 320+ тестов, ≈ 7 минут: запускать в фоне, вывод в файл.

## Как тестировать с толком, а не много

Порядок для любой правки; дорогое — один раз в конце.

1. **Связанное с правкой**: `check.sh` сам берёт тесты изменённых файлов.
   Чаще ошибавшиеся места видно в журнале: `scripts/checks.py plan`.
2. **Случайный пользователь** вместо перебора руками: `SEEDS=100-105 STEPS=30
   flutter test test/random_user_test.dart` (около минуты). Каждый раз новые
   номера; найденный номер повторяет тот же путь. Экран и размер букв меняются
   от номера: пара условий ловит большинство сбоев, все 12 сочетаний — за 12
   номеров подряд.
3. **Правила, верные всегда**, важнее числа шагов: без них видны только падения.
   Уже есть: после замка и входа записи те же; нет двойных глав и вложений;
   запись читается обратно. Новая функция с данными — добавить её правило в
   `_wrongIn`.
4. **Проверить сам тест**: убрать исправление или сломать строку — тест обязан
   упасть. Иначе он ничего не сторожит.
5. **Вид** — снимок только изменённых экранов.
6. **Весь набор** — один раз перед сборкой; упавшее чинить и повторять отдельно.

## Полная проверка: чем обойти всё

- `every_screen_test` (общие экраны), `every_note_test` (заметки всех видов),
  `every_place_test` (что открывается из заметок и файлов): малый телефон,
  крупные буквы, ничего не должно падать и вылезать. `NOTTY_SHOTS=<папка>` —
  снимок каждого экрана.
- `safety_test` — копии, замок во время работы, имена из-под пароля.
- `odd_texts_test` — всё, что читает тексты и файлы, на случайном и испорченном;
  новый разборщик добавить в `readers`.

## Живые данные

Ответы Shikimori, на которых правила проверены, лежат в `test/fixtures/`
(`shiki_franchise_<id>.json`). Новый случай с реального тайтла — сохранить
ответ туда (`scripts/shiki.sh` + `curl`) и добавить проверку.
