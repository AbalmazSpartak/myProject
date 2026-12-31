# ui-check — проход по экранам Stream на симуляторе

Проверка «ничего не пропало» при смене оформления (см. `design/stream-glass/FEATURES.md`).

```
# 1. Собрать Stream для симулятора (команда из CLAUDE.md, -derivedDataPath build/DerivedData)
# 2. Пройти экраны в нужных оформлениях (≈5 мин каждое)
./scripts/ui-check/run.sh classic
./scripts/ui-check/run.sh glass
# 3. Сравнить
./scripts/ui-check/compare.sh build/ui-check/classic build/ui-check/glass
```

- `run.sh <classic|sketch|glass> [папка]` ставит Stream на симулятор начисто (SIM_NAME, по умолчанию iPhone 18 Pro),
  добавляет «Pride and Prejudice» (скачивается один раз в `build/ui-check/book`), открывает 29 экранов в светлой и тёмной
  теме и сохраняет `build/ui-check/<оформление>/{light,dark}/NN-экран.png` и `.controls.txt` — управление с подписями.
  Ошибки шагов (кнопка не нашлась) — в `problems-<темы>.txt`, выход 1.
- `THEMES=dark ./scripts/ui-check/run.sh glass` — только одна тема. У каждого симулятора своя рабочая папка, поэтому проходы на разных
  симуляторах (`SIM_NAME`) друг другу не мешают. Но два симулятора сразу Mac с 16 ГБ памяти перегружают (проверено 2026-12-27).
- `compare.sh A B` — для каждого экрана: что из управления A пропало в B (выход 1), что добавилось, доля отличающихся пикселей.
  Минуты чтения, размеры и даты в подписях не сравниваются: от прохода к проходу они свои.
- `Driver/` — UI-тест (XCUITest) без своего приложения: управляет установленным Stream по командам из файла.
  Оформление передаётся аргументом запуска `-app_design`, настройки на диске не меняются. `drive` — отправить команды
  вручную (`UICHECK_DIR=build/ui-check/work/driver ./scripts/ui-check/drive "tree"`), пока идёт `run.sh`.
- Язык приложения — русский при любом языке симулятора (аргумент запуска `-AppleLanguages (ru)`): шаги ищут русские подписи.
  Без подписи и значка — не учитываются. Другие аргументы запуска — в `UICHECK_ARGS`, например крупный текст:
  `UICHECK_ARGS="-UIPreferredContentSizeCategoryName UICTContentSizeCategoryXXXL" ./scripts/ui-check/run.sh glass`.
- **Проход без звука:** `run.sh` собирает `mute.m` и подключает к приложению (`UICHECK_MUTE` → `DYLD_INSERT_LIBRARIES`) — громкость голоса и
  записей 0, иначе книга читается вслух на весь Mac. Проверяешь плеер вручную — запускай приложение тоже через пульт, а не `simctl launch`.
- `turn side` и `turn up` в `drive` — повернуть iPhone на бок и обратно.
- Книгу симулятор открывает только из `/tmp`: из `~/Documents` — «Operation not permitted».
