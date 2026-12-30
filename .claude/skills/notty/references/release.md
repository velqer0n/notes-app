# Коммит, CI, APK

- Ветка разработки задаётся сессией (см. системные указания); пуш
  `git push -u origin <ветка>` с повтором при сетевой ошибке.
- В коммит: `git add -A lib test README.md` (+ `.github`, `android`,
  `.claude/skills` если менялись). Никогда: keystore, пароли подписи.
- Каждый пуш собирает APK 1.0.<номер запуска> (≈40 мин). Статус:

```bash
gh api "repos/velqer0n/notes-app/actions/runs?branch=<ветка>&per_page=1" \
  --jq '.workflow_runs[0]|"\(.head_sha) \(.run_number) \(.status) \(.conclusion)"'
```

- Ждать в фоне (run_in_background) циклом `until … head_sha == мой && completed`,
  затем проверить ссылку `curl -sIL -o /dev/null -w "%{http_code}"`:
  `https://github.com/velqer0n/notty-releases/releases/download/v1.0.N/notty-1.0.N-arm64-v8a.apk`
- Новый пуш до конца сборки — старое ожидание остановить, ждать новое.
- Пользователю — **страницу выпуска**, а не прямую ссылку на APK (просил не раз:
  по прямой открывается пустая вкладка и загрузка застревает):
  `https://github.com/velqer0n/notty-releases/releases/tag/v1.0.N`, и коротко, что в сборке.
  Напомнить, что само приложение обновляется меньшей загрузкой.
- **Не пушить правки `.github/workflows/`, пока идёт сборка**: GitHub не даст
  выпустить коммит, у которого файлы сборок другие, чем в конце ветки (403
  «Resource not accessible by integration» на шаге release; повтор не поможет,
  нужен новый пуш).

- «Что нового» в приложении — это `whats_new.md` целиком: перед каждой сборкой переписать его по-русски, для пользователя.
- `Opened again` (`again.yml`, `tool/again.sh`): закрывает и открывает приложение на эмуляторе; снимки в artifact `again`.
