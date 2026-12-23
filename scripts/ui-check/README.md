# ui-check — проход по экранам Stream на симуляторе

Проверка «ничего не пропало» при смене оформления (см. `design/stream-glass/FEATURES.md`).

```
# 1. Собрать Stream для симулятора (команда из CLAUDE.md, -derivedDataPath build/DerivedData)
# 2. Пройти экраны в нужных оформлениях (≈4 мин каждое)
./scripts/ui-check/run.sh classic
./scripts/ui-check/run.sh glass
# 3. Сравнить
./scripts/ui-check/compare.sh build/ui-check/classic build/ui-check/glass
```

- `run.sh <classic|sketch|glass> [папка]` ставит Stream на симулятор начисто (SIM_NAME, по умолчанию iPhone 17),
  добавляет «Pride and Prejudice» (скачивается один раз в `build/ui-check/book`), открывает 17 экранов в светлой и тёмной
  теме и сохраняет `build/ui-check/<оформление>/{light,dark}/NN-экран.png` и `.controls.txt` — управление с подписями.
  Ошибки шагов (кнопка не нашлась) — в `problems.txt`, выход 1.
- `compare.sh A B` — для каждого экрана: что из управления A пропало в B (выход 1), что добавилось, доля отличающихся пикселей.
- `Driver/` — UI-тест (XCUITest) без своего приложения: управляет установленным Stream по командам из файла.
  Оформление передаётся аргументом запуска `-app_design`, настройки на диске не меняются. `drive` — отправить команды
  вручную (`UICHECK_DIR=build/ui-check/work/driver ./scripts/ui-check/drive "tree"`), пока идёт `run.sh`.
- Подписи кнопок — на языке интерфейса Stream в симуляторе (сейчас русские). Без подписи и значка — не учитываются.
- Книгу симулятор открывает только из `/tmp`: из `~/Documents` — «Operation not permitted».
