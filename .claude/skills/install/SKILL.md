---
name: install
description: Собрать приложение (LexiStream, Stream или WordLearner — по текущей ветке) и поставить на iPhone пользователя. Использовать, когда пользователь пишет «/install», «поставь на телефон», «установи на iPhone».
---

# /install — сборка и установка на iPhone

Делай шаги по порядку. На каждом шаге при ошибке — остановись и коротко объясни по-русски, что случилось.

## 1. Что собираем
- `git branch --show-current`: `lexistream-dev` → LexiStream (`com.personalteam.lexistream`), `stream` → Stream, только читалка (`com.personalteam.stream`), `main` → WordLearner.
- LexiStream и Stream — разные приложения, на iPhone стоят рядом. Stream собирается и ставится только из своей папки `/Users/spartak/Documents/myProject/test-git-stream` (git worktree, ветка `stream`; основная папка остаётся на `lexistream-dev` — там работают и другие окна). В ней к команде сборки добавь `-derivedDataPath build/DerivedData`, а приложение бери из `build/DerivedData/Build/Products/Debug-iphoneos/myProject.app`.
- **Stream — по правилу из CLAUDE.md «Stream: завершение задачи и установка на iPhone».** Работаешь в другой ветке — сначала влей её в `stream` по этому правилу, потом собирай в `test-git-stream`. Ставить прямо из своей ветки нельзя: это заменит на телефоне версию с работой других чатов.
- Исключение — пробная версия: только если пользователь сам попросил поставить из этой ветки (см. шаг 4). Собирай её в папке той ветки, тоже с `-derivedDataPath build/DerivedData`.
- `git status --short` в папке сборки. Stream: есть чужие незакоммиченные правки — не собирай и не ставь, сначала спроси пользователя (они попадут в сборку). LexiStream и WordLearner: просто упомяни это; сборка возьмёт файлы как есть.

## 2. Телефон доступен?
```
xcrun devicectl device info lockState --device 00008101-000208E23CD0001E
```
- `passcodeRequired: false` — дальше без вопросов.
- `passcodeRequired: true` или телефон не найден — написать «нужен телефон — разблокируйте» и ждать. Сборку (шаг 3) можно запустить заранее.
- Только iPhone. Про iPad в ответе не писать.

## 3. Сборка (команда из CLAUDE.md)
```
xcodebuild -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates build 2>&1 | tee /tmp/claude-501/install-build.log | tail -5
```
- Только `-scheme`, не `-target`.
- Проверь, что код правда скомпилирован: `grep -c SwiftCompile /tmp/claude-501/install-build.log`. Если 0 после правок в исходниках — сборке не верить, сказать пользователю.
- При `BUILD FAILED`: показать первые ошибки (`grep -E "error:" … | head -10`), не устанавливать.

## 4. Установка
Сначала найди приложение, отдельной командой:
- Stream: `/Users/spartak/Documents/myProject/test-git-stream/build/DerivedData/Build/Products/Debug-iphoneos/myProject.app`.
- LexiStream и WordLearner: самая свежая сборка в общей папке:
```
ls -dt ~/Library/Developer/Xcode/DerivedData/myProject-*/Build/Products/Debug-iphoneos/myProject.app | head -1
```

Проверь его и убедись, что bundle id — от нужного приложения:
```
python3 scripts/check_stream_install.py /полный/путь/myProject.app
plutil -extract CFBundleIdentifier raw /полный/путь/myProject.app/Info.plist
```
Написано «Установка на iPhone остановлена» — не ставь, сделай то, что сказано в причине. Нет `scripts/check_stream_install.py` (ветка ещё без него) — для LexiStream и WordLearner пропусти эту строку.

Потом ставь, вписав путь целиком — без `$APP`, `~` и `*`, иначе hook `stream-install-guard.sh` остановит команду (для любого приложения):
```
xcrun devicectl device install app --device 00008101-000208E23CD0001E /полный/путь/myProject.app
```
- Пробная версия Stream из другой ветки — **только если пользователь сам попросил поставить из этой ветки**: перед обеими командами (проверкой и установкой) добавь `STREAM_TRIAL_BRANCH=<ветка>`, с точным именем ветки, из которой собрано приложение. Сам этот признак не добавляй, даже если проверка остановила установку. Для `stream` с чужими незакоммиченными правками — так же, если пользователь разрешил после вопроса.
- Если ошибка подписи или профиль истёк — повторить шаг 3 (там уже `-allowProvisioningUpdates`), потом шаг 4.

## 5. Отчёт
Не пиши, что приложение обновлено, пока установка не прошла. Для Stream напиши, что проверить на телефоне.
Коротко, по формату пользователя: «Что сделано» (какое приложение, ветка, коммит `git log -1 --oneline` в папке сборки, установлено — только если команда установки прошла) → «На что обратить внимание» (предупреждения, если были). Если работа требует проверки на телефоне — напомнить про карточку проверки на доске TaskForge.
