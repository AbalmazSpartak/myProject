---
name: finish
description: Завершить задачу по Stream — закоммитить, влить в stream, отправить на GitHub и поставить на iPhone. Использовать, когда пользователь пишет «/finish», «заверши задачу», или когда задача, меняющая приложение Stream, закончена.
---

# /finish — завершение задачи по Stream

Делай шаги по порядку. На каждом шаге при ошибке — остановись и коротко объясни по-русски, что случилось.
Правило и все запреты — в CLAUDE.md, «Stream: завершение задачи и установка на iPhone». Прочитай их перед началом.

## 1. Свои правки
- `git branch --show-current`: `lexistream-dev` (LexiStream) или `main` (WordLearner) — остановись и скажи, что `/finish` только для Stream.
- `git status --short` и `git diff`: закоммить только свои правки, добавляя файлы по именам (не `git add -A`). Чужие не трогай и упомяни в отчёте. Не ясно, чьи правки, — спроси.
- Сообщение коммита — в стиле истории (`git log -5`): заголовок, пустая строка, описание.

## 2. Свежий stream, сборка и тесты
```
git fetch origin
git log --oneline stream..origin/stream
git merge stream
```
- Вторая команда что-то показала — на GitHub есть коммиты, которых нет в местной ветке `stream`. Сначала обнови её: `git -C /Users/spartak/Documents/myProject/test-git-stream merge --ff-only origin/stream` (только если там нет незакоммиченных правок), потом вливай. Не обновляется — остановись и объясни.
- Работаешь прямо в `stream` — вливать нечего, переходи к сборке.
- Конфликт, который нельзя уверенно разобрать: `git merge --abort`, остановись и объясни.
```
xcodebuild -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS Simulator' -configuration Debug -derivedDataPath build/DerivedData build 2>&1 | tee /tmp/claude-501/finish-build.log | tail -5
./scripts/run_tests.sh
```
- Нужны `BUILD SUCCEEDED` и «ИТОГ: всё в порядке». Менялся код, а `grep -c SwiftCompile /tmp/claude-501/finish-build.log` даёт 0 — сборке не верить.
- Не прошло — не вливай и не ставь, покажи первые ошибки.
- Менялись только макеты, тексты или документация — сборка не нужна, тесты запусти.

## 3. В stream и на GitHub
```
git -C /Users/spartak/Documents/myProject/test-git-stream status --short --branch
git -C /Users/spartak/Documents/myProject/test-git-stream merge --ff-only <своя ветка>
git fetch origin
git push origin stream:stream
```
- Первая команда должна показать ветку `stream` без правок. Есть чужие незакоммиченные правки — остановись и спроси пользователя.
- `--ff-only` не прошёл или GitHub отклонил push — `stream` ушёл вперёд: повтори шаг 2, потом этот. Никакого force.
- Проверь, что отправлено: `git fetch origin`, затем `git rev-parse stream origin/stream` — два одинаковых хеша.

## 4. iPhone
- Изменилось приложение — поставь его навыком `/install` из папки `/Users/spartak/Documents/myProject/test-git-stream`.
- Менялись только макеты, тексты или документация — установку пропусти.

## 5. Отчёт
Коротко: что сделано → коммит (`git log -1 --oneline`) и что `stream` отправлен → установлено ли на iPhone (если нет — почему) → что проверить на телефоне.
