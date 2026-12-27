---
name: install
description: Собрать приложение (LexiStream, Stream или WordLearner — по текущей ветке) и поставить на iPhone пользователя. Использовать, когда пользователь пишет «/install», «поставь на телефон», «установи на iPhone».
---

# /install — сборка и установка на iPhone

Делай шаги по порядку. На каждом шаге при ошибке — остановись, сними свою очередь, если взял, и коротко объясни по-русски, что случилось.
Сборку и ожидание очереди запускай с `timeout: 600000` или в фоне, без `| tail` и `| tee`: потеряется код выхода.

## 1. Что собираем
- `git branch --show-current`: `lexistream-dev` → LexiStream (`com.personalteam.lexistream`), `stream` → Stream, только читалка (`com.personalteam.stream`), `main` → WordLearner. LexiStream и Stream — разные приложения, на iPhone стоят рядом.
- **Stream — только из `/Users/spartak/Documents/myProject/test-git-stream`, ветка `stream`**, по правилу из CLAUDE.md «Stream: завершение задачи и установка на iPhone». Работаешь в другой ветке — сначала `/finish`: установка из своей ветки заменит на телефоне версию с работой других чатов.
- Исключение — пробная версия: только если пользователь сам попросил поставить из этой ветки (см. шаг 4). Собирай её той же командой Stream, но в папке той ветки.
- `git status --short` в папке сборки. Stream: есть чужие незакоммиченные правки — не собирай и не ставь, спроси пользователя (они попадут в сборку). LexiStream и WordLearner: просто упомяни.

## 2. Очередь и отправка (только Stream)
Пришёл из `/finish` — очередь уже взята, пропусти этот шаг, ключ тот же. Иначе:
```
python3 scripts/stream_lock.py take "<чат или задача>"
git fetch origin
git rev-parse stream origin/stream
```
- Запомни ключ. Снимай сразу после установки, при любой остановке и перед любым вопросом пользователю: `python3 scripts/stream_lock.py release <ключ>`.
- Код 1 — занято: скажи, кто держит и как давно, и спроси. Чужую не снимай; `release --force` — только с разрешения пользователя.
- Хеши разные (не для пробной версии): `stream` впереди — посмотри `git log origin/stream..stream`, отправь `git push origin stream:stream` без force и сравни снова; впереди GitHub — `git merge --ff-only origin/stream`. Не совпало — не ставь.

## 3. Сборка
**Stream**, из `test-git-stream` (пробная — из папки её ветки):
```
./scripts/checked_build.sh stream-iphone -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS' -configuration Debug -derivedDataPath build/DerivedData -allowProvisioningUpdates build
```
**LexiStream** (и WordLearner), из папки её ветки:
```
/Users/spartak/Documents/myProject/test-git-stream/scripts/checked_build.sh lexistream-iphone -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates build
```
- Только `-scheme`, не `-target`. Журнал у каждого запуска свой, путь печатается в начале.
- Код 0 — собрано. Код 3 — `SwiftCompile: 0`: если код менялся с прошлой сборки, не верить и не ставить. Код 4 — меньше 8 ГБ на диске: скажи, сам ничего не удаляй. Другой — ошибка: покажи её, не ставь.

## 4. Установка
Приложение:
- Stream: `<папка сборки>/build/DerivedData/Build/Products/Debug-iphoneos/myProject.app`.
- LexiStream и WordLearner — самая свежая сборка: `ls -dt ~/Library/Developer/Xcode/DerivedData/myProject-*/Build/Products/Debug-iphoneos/myProject.app | head -1`

```
python3 /Users/spartak/Documents/myProject/test-git-stream/scripts/check_stream_install.py /полный/путь/myProject.app
plutil -extract CFBundleIdentifier raw /полный/путь/myProject.app/Info.plist
/Users/spartak/Documents/myProject/test-git-stream/scripts/wait_iphone.sh 0
```
Bundle id должен быть от нужного приложения. Написано «Установка на iPhone остановлена» — не ставь, сделай то, что сказано в причине. Телефон доступен — ставь, вписав путь целиком: с `$APP`, `~` или `*` hook `stream-install-guard.sh` остановит команду.
```
xcrun devicectl device install app --device 00008101-000208E23CD0001E /полный/путь/myProject.app
```
- Поставил — сразу сними очередь.
- Пробная версия Stream — **только если пользователь сам попросил поставить из этой ветки**: перед проверкой и установкой добавь `STREAM_TRIAL_BRANCH=<ветка>` с точным именем ветки, из которой собрано. Сам этот признак не добавляй, даже если проверка остановила установку. Для `stream` с чужими незакоммиченными правками — так же, если пользователь разрешил после вопроса.
- Ошибка подписи или профиль истёк — повтори шаги 3 и 4.

### Телефон заблокирован или не найден
1. Stream: сними очередь, чтобы не держать других. Напиши «нужен телефон — разблокируйте».
2. Stream: `/Users/spartak/Documents/myProject/test-git-stream/scripts/deliver_stream.sh`. Скрипт ждёт телефон 2 минуты, сам берёт и снимает очередь, пересобирает, если `stream` ушёл вперёд, проверяет и ставит. LexiStream, WordLearner и пробная версия: `wait_iphone.sh` (те же 2 минуты), потом команда установки; для пробной — снова взяв очередь.
3. Не дождались — больше не жди. Напиши: всё остальное готово, осталась только установка; разблокируйте iPhone и напишите `/install` или выполните в Терминале команду. Для Stream это `deliver_stream.sh` с полным путём, для остальных — команда установки с полным путём (если код с тех пор менялся, сначала сборка).

Только iPhone. Про iPad в ответе не писать.

## 5. Отчёт
Не пиши, что приложение обновлено, пока установка не прошла. Коротко: «Что сделано» (приложение, ветка, установленный коммит, установлено ли; из `/finish` — список вошедших коммитов) → «На что обратить внимание» (предупреждения, если были) → для Stream, что проверить на телефоне. Нужна проверка на телефоне — напомни про карточку на доске TaskForge.
