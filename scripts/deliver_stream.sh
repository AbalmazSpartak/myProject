#!/bin/bash
# Доставка Stream на iPhone позже, когда телефон разблокирован (навык /install). Запуск: <test-git-stream>/scripts/deliver_stream.sh
# Ждёт телефон (до 2 минут), берёт очередь, пересобирает, если stream ушёл вперёд, ставит и снимает очередь.
set -u
cd "$(dirname "$0")/.." || exit 1
unset STREAM_TRIAL_BRANCH  # пробные версии — только через /install
app="$PWD/build/DerivedData/Build/Products/Debug-iphoneos/myProject.app"

./scripts/wait_iphone.sh "${PHONE_WAIT:-120}" || exit 1
key=$(python3 scripts/stream_lock.py take "доставка Stream на iPhone") || exit 1
trap 'python3 scripts/stream_lock.py release "$key"' EXIT

if [ "$(git branch --show-current)" != stream ] || [ -n "$(git status --porcelain)" ]; then
  echo "Не ставлю: в $PWD не ветка stream или есть незакоммиченные правки"; exit 1
fi
git fetch -q origin stream || echo "GitHub недоступен, сравниваю с последним известным origin/stream"
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/stream)" ]; then
  echo "Не ставлю: stream не совпадает с origin/stream. Сначала отправь или обнови stream (навык /finish)"; exit 1
fi
if [ ! -d "$app" ] || [ "$(cat build/DerivedData/built-commit-stream-iphone 2>/dev/null)" != "$(git rev-parse HEAD)" ]; then
  echo "Сборка не от последнего коммита stream, пересобираю (несколько минут)"
  ./scripts/checked_build.sh stream-iphone -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS' \
    -configuration Debug -derivedDataPath build/DerivedData -allowProvisioningUpdates build || exit
fi
python3 scripts/check_stream_install.py "$app" || exit
xcrun devicectl device install app --device 00008101-000208E23CD0001E "$app" || { echo "Установка не прошла"; exit 1; }
echo "На iPhone установлен Stream, коммит $(git log -1 --format='%h %s')"
