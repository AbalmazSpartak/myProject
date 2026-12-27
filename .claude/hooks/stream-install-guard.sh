#!/bin/bash
# PreToolUse (Bash): Stream ставится на iPhone только из ветки stream без незакоммиченных правок
# (правило из CLAUDE.md «Stream: завершение задачи и установка на iPhone»). Сама проверка — scripts/check_stream_install.py.
input=$(cat)
# Посторонние команды — сразу дальше, без запуска Python
case "$input" in *devicectl*) ;; *) exit 0 ;; esac
printf '%s' "$input" | python3 "$(dirname "$0")/../../scripts/check_stream_install.py" --hook
code=$?
[ $code -eq 0 ] && exit 0
# Любой другой код Claude Code счёл бы несрочной ошибкой и пропустил бы команду, а 2 — блокирует
[ $code -ne 2 ] && echo "Проверка установки Stream не запустилась (код $code), поэтому команда с devicectl остановлена. Проверь scripts/check_stream_install.py и python3." >&2
exit 2
