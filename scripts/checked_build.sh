#!/bin/bash
# xcodebuild с проверками. Запуск из папки проекта: checked_build.sh <метка> <аргументы xcodebuild…>
# Весь журнал — в отдельном файле, на экран только итог, поэтому «| tail» не нужен (он съел бы код выхода).
# Коды: 0 — собрано; 3 — BUILD SUCCEEDED, но ни один файл Swift не скомпилирован; 4 — мало места; другое — ошибка сборки.
set -u
label=$1; shift
need_gb=${MIN_FREE_GB:-8}

free_gb=$(( $(df -k . | awk 'NR == 2 { print $4 }') / 1048576 ))
if [ "$free_gb" -lt "$need_gb" ]; then
  echo "МАЛО МЕСТА: свободно $free_gb ГБ, нужно хотя бы $need_gb. Сборка не начата. Ничего не удаляй сам, спроси пользователя." >&2
  exit 4
fi

logs=${BUILD_LOG_DIR:-/tmp/claude-$(id -u)/builds}
mkdir -p "$logs" || exit 1
log="$logs/$label-$(date +%Y%m%d-%H%M%S)-$$.log"

# built-commit-<метка> в DerivedData: из какого коммита собрано (пишется, только если правок не было)
marker=""; previous=""; args=("$@")
for ((i = 0; i < ${#args[@]} - 1; i++)); do
  [ "${args[$i]}" = "-derivedDataPath" ] && marker="${args[$((i + 1))]}/built-commit-$label"
done
clean_head() { [ -z "$(git status --porcelain 2>&1)" ] && git rev-parse HEAD; }
head=$(clean_head)
if [ -n "$marker" ]; then
  previous=$(cat "$marker" 2>/dev/null)
  [ -z "$head" ] && rm -f "$marker"
fi

echo "Журнал: $log"
xcodebuild "$@" > "$log" 2>&1
code=$?
if [ $code -ne 0 ] || ! grep -q "BUILD SUCCEEDED" "$log"; then
  [ $code -eq 0 ] && code=1
  echo "СБОРКА НЕ ПРОШЛА (код $code)"
  grep -E "error:" "$log" | sort -u | head -10
  tail -5 "$log"
  exit $code
fi

compiled=$(grep -c "SwiftCompile" "$log")
if [ "$compiled" -eq 0 ]; then
  # Ноль — нормально, только если с прошлой удачной сборки код не менялся
  if [ -z "$previous" ] || [ -z "$head" ] || ! git diff --quiet "$previous" "$head" -- '*.swift' 2>/dev/null; then
    echo "BUILD SUCCEEDED, но SwiftCompile: 0. Если код менялся с прошлой сборки, ей не верить: не ставь и скажи пользователю."
    exit 3
  fi
fi
if [ -n "$marker" ]; then
  if [ -n "$head" ] && [ "$(clean_head)" = "$head" ]; then echo "$head" > "$marker"; else rm -f "$marker"; fi
fi
echo "BUILD SUCCEEDED, SwiftCompile: $compiled, коммит ${head:-с незакоммиченными правками}"
