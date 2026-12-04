---
name: deploy-worker
description: Выложить сервер (Cloudflare Worker из server/account, server/ai или server/word-race) через wrangler — только по команде пользователя «/deploy-worker <имя>». Перед выкладкой проверяет, что ключи не попали в код, и показывает лимиты и бюджет.
disable-model-invocation: true
argument-hint: account | ai | word-race
---

# /deploy-worker — выкладка сервера

Выкладка видна всем пользователям приложения сразу. Делай шаги по порядку; при любой ошибке — остановись и коротко объясни по-русски, что случилось.

## 1. Какой сервер
- Аргумент: `account`, `ai` или `word-race` → папка `server/<имя>`. Нет аргумента или другое имя — спроси, какой выкладывать (покажи три варианта).
- `git branch --show-current` и `git status --short -- server/<имя>`: покажи, есть ли незакоммиченные правки в этой папке. Выкладывается то, что лежит на диске, даже без коммита — скажи об этом, если правки есть.
- `git log -3 --oneline -- server/<имя>` — что менялось последним.

## 2. Ключи не попали в код
- Файлы с ключами (`.dev.vars`, `.env`) не открывать — их закрывает защита ключей (хук `secrets-guard.sh`).
- `git status --short --ignored -- server/<имя>` — файл с ключами должен быть в списке игнорируемых (`!!`), а не новых (`??`) или изменённых.
- Поиск ключей в коде (без node_modules):
  ```
  grep -rnE "sk-ant-[A-Za-z0-9_-]{10,}|re_[A-Za-z0-9]{20,}|(api[_-]?key|secret|token|password)[\"']?[[:space:]]*[:=][[:space:]]*[\"'][^\"']{12,}" server/<имя> --include='*.js' --include='*.ts' --include='*.toml' --include='*.json' --exclude-dir=node_modules
  ```
  Нашлось что-то похожее на настоящий ключ — **остановиться**, показать файл:строку (сам ключ замазать) и не выкладывать.
- В `wrangler.toml` в `[vars]` должны быть только открытые настройки. Ключи — только через `npx wrangler secret put`.

## 3. Лимиты и бюджет (показать таблицей)
- `server/ai`: `MONTHLY_BUDGET_USD` из `wrangler.toml` и константы в начале `worker.js`:
  `grep -nE "^const [A-Z_]+ = [0-9]" server/ai/worker.js` — DAILY_CREDITS, PER_MINUTE, DEFAULT_MONTHLY_BUDGET, WORDS_PER_DAY, WORDS_PER_REQUEST, IP_* и т.д. Объясни каждую простыми словами.
- `server/account`: константы входа (CODES_PER_HOUR, LOGIN_ATTEMPTS, MAX_SESSIONS …) тем же grep.
- `server/word-race`: MAX_PLAYERS и прочие константы.
- Если в рабочей копии лимиты изменены (`git diff -- server/<имя>`), покажи «было → стало».
- Текущие расходы (`GET /stats` у ai) требуют ADMIN_KEY — не спрашивай ключ; если пользователь сам захочет, предложи открыть /stats у себя.

## 4. Пробная сборка
```
cd server/<имя> && npx --yes wrangler@latest deploy --dry-run
```
Ошибка — показать её и остановиться.

## 5. Подтверждение и выкладка
- Коротко: какой сервер, что изменилось с прошлой выкладки (коммиты из шага 1), ключи — чисто, лимиты — таблица из шага 3.
- Спроси «Выкладываю?» и жди ответа «да». Без него не выкладывать.
- После «да»: `cd server/<имя> && npx --yes wrangler@latest deploy`. Покажи адрес и Version ID из вывода.

## 6. Проверка после выкладки
- `cd server/<имя> && npx --yes wrangler@latest deployments list | head -15` — новая версия первая.
- Если пошли ошибки — подскажи откат: `npx wrangler rollback` (только по команде пользователя).

## Отчёт
Начни с «Что сделано» (сервер, версия, лимиты), затем «На что обратить внимание» (незакоммиченные правки, изменённые лимиты, что проверить в приложении).
