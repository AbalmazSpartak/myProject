#!/bin/zsh
# Проход по 27 экранам Stream на симуляторе — в светлой и тёмной теме, в выбранном оформлении.
# На каждом экране: скриншот (.png) и список управления (.controls.txt) — по нему compare.sh проверяет, что ничего не пропало.
#
#   ./scripts/ui-check/run.sh classic            → build/ui-check/classic/{light,dark}/NN-экран.{png,controls.txt}
#   ./scripts/ui-check/run.sh glass [папка]
#   THEMES=dark ./scripts/ui-check/run.sh glass   → только тёмная тема
#
# Перед запуском собери Stream для симулятора (CLAUDE.md, с -derivedDataPath build/DerivedData). Приложение ставится
# начисто, книга — «Pride and Prejudice» с Project Gutenberg (скачивается один раз в build/ui-check/book).
# Симулятор — SIM_NAME (по умолчанию iPhone 18 Pro, новейшая iOS).
set -u
DESIGN=${1:-classic}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT=${2:-$ROOT/build/ui-check/$DESIGN}
OUT=${OUT:A}   # пульт пишет снимки сам и понимает только полный путь
THEMES=(${=THEMES:-light dark})
HERE=$ROOT/scripts/ui-check
APP=$ROOT/build/DerivedData/Build/Products/Debug-iphonesimulator/myProject.app
BUNDLE=com.personalteam.stream
BOOK=$ROOT/build/ui-check/book/pride-and-prejudice.epub
FAILS=$OUT/problems-${(j:-:)THEMES}.txt

[ -d "$APP" ] || { echo "Нет сборки для симулятора: $APP"; exit 1; }
UDID=$(xcrun simctl list devices available -j | SIM_NAME="${SIM_NAME:-iPhone 18 Pro}" python3 -c '
import json, os, sys
name = os.environ["SIM_NAME"]
devices = json.load(sys.stdin)["devices"]
found = [(rt, d["udid"]) for rt, ds in devices.items() if "iOS" in rt for d in ds if d["name"] == name]
print(sorted(found)[-1][1] if found else "")')
[ -n "$UDID" ] || { echo "Нет симулятора «${SIM_NAME:-iPhone 18 Pro}»"; exit 1; }

# У каждого симулятора своя рабочая папка: проходы на разных симуляторах не мешают друг другу
WORK=$ROOT/build/ui-check/work/$UDID
export UICHECK_DIR=$WORK/driver

echo "Оформление: $DESIGN · темы: $THEMES · симулятор $UDID · результат: $OUT"
for theme in $THEMES; do rm -rf "$OUT/$theme"; done
rm -rf "$UICHECK_DIR"; mkdir -p "$OUT" "$UICHECK_DIR" "$(dirname $BOOK)"
: > $FAILS

if [ ! -s "$BOOK" ]; then
  curl -sSL -o "$BOOK" "https://www.gutenberg.org/ebooks/1342.epub3.images" || { echo "Не скачалась книга"; exit 1; }
fi

xcrun simctl boot $UDID 2>/dev/null
xcrun simctl bootstatus $UDID -b > /dev/null
xcrun simctl status_bar $UDID override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
xcrun simctl ui $UDID appearance ${THEMES[1]}
xcrun simctl uninstall $UDID $BUNDLE 2>/dev/null
xcrun simctl install $UDID "$APP" || exit 1

# Пульт: собрать (быстро, если уже собран) и запустить в фоне — он сам запускает Stream с нужным оформлением
xcodebuild -project $HERE/Driver/Driver.xcodeproj -scheme Driver -destination "id=$UDID" -derivedDataPath $WORK/dd build-for-testing > $WORK/driver-build.log 2>&1 \
  || { echo "Пульт не собрался: $WORK/driver-build.log"; exit 1; }
# Звук выключен: книга не читается вслух на весь Mac. Библиотека — в /tmp: из ~/Documents симулятор её не загрузит
MUTE=/tmp/stream-ui-check-mute.dylib
xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=18.0 -dynamiclib -fobjc-arc \
  -framework Foundation -framework AVFoundation -o $MUTE $HERE/mute.m || { echo "Не собралась mute.m"; exit 1; }
TEST_RUNNER_UICHECK_DIR=$UICHECK_DIR TEST_RUNNER_UICHECK_DESIGN=$DESIGN TEST_RUNNER_UICHECK_ARGS="${UICHECK_ARGS:-}" TEST_RUNNER_UICHECK_MUTE=$MUTE \
  xcodebuild -project $HERE/Driver/Driver.xcodeproj -scheme Driver -destination "id=$UDID" -derivedDataPath $WORK/dd test-without-building > $WORK/driver-test.log 2>&1 &
RUNNER=$!
for i in $(seq 1 240); do [ -f $UICHECK_DIR/ready.txt ] && break; sleep 0.5; done
[ -f $UICHECK_DIR/ready.txt ] || { echo "Пульт не запустился: $WORK/driver-test.log"; kill $RUNNER; exit 1; }

# Шаги; ответы с NOT FOUND / ERR / TIMEOUT — в problems.txt
step() {
  local result
  result=$($HERE/drive "$@")
  print -r -- "$result" | grep -E "NOT FOUND|ERR|TIMEOUT|unknown" >> $FAILS
  print -r -- "$result" | grep -E "^saved .*controls" | sed 's/^saved /  /;s/\.controls\.txt$//'
}

# Книга: открыть файл — Stream добавит её и откроет читалку; дальше глава 4 (обычный текст) и в библиотеку.
# Из ~/Documents симулятор файл не откроет (Operation not permitted) — открываем копию из /tmp
OPEN=/tmp/stream-ui-check-$UDID.epub
cp "$BOOK" $OPEN
xcrun simctl openurl $UDID "file://$OPEN" || { echo "Книга не открылась"; $HERE/drive quit > /dev/null; exit 1; }
step "wait 8" "tap Содержание" "wait 1.5" "tap Глава 4" "wait 2" "tap Книги" "wait 2"

pass() {
  local T=$OUT/$1
  echo "$1:"
  step "screen $T/01-library" \
       "tap Страница книги" "wait 2" "screen $T/02-book-page" \
       "tap Продолжить" "wait 2.5" "screen $T/03-reader-controls" \
       "tapxy 390 450" "wait 1.5" "screen $T/04-reader-clean" \
       "tapxy 12 450" "wait 1.2" "press 150 300 1.2" "wait 1.5" "screen $T/05-selection" \
       "tap Ещё" "wait 1" "screen $T/06-selection-more" "tapxy 200 120" "wait 0.8" "tap Снять выделение" "wait 1"
  # Содержание: выбор главы закрывает окно. «Вид» открыт поверх живой страницы — его содержимого в списке управления нет,
  # только на скриншоте; закрывается нажатием на страницу
  step "tapxy 201 87" "wait 1" "tap Содержание" "wait 1.5" "screen $T/07-contents" \
       "tap Пометки" "wait 1" "screen $T/08-marks" "tap Герои и места" "wait 2.5" "screen $T/09-names" \
       "tap Главы" "wait 0.8" "tap Глава 4" "wait 1.5" "tap Вид" "wait 1.5" "screen $T/10-look" "tapxy 200 200" "wait 1.2" \
       "tap Ещё" "wait 1.2" "screen $T/11-more-menu" "tapxy 60 650" "wait 0.8" \
       "tap Режим" "wait 1.2" "screen $T/12-mode-menu"
  step "tap Автопрокрутка" "wait 3" "screen $T/13-autoscroll" "tap Выключить автопрокрутку" "wait 1" \
       "tapxy 201 87" "wait 1" "tap Слушать" "wait 3" "screen $T/14-listening" \
       "tap Озвучка · Глава 4" "wait 2.5" "screen $T/15-player" "tap Скрыть плеер" "wait 1.2" "tap Стоп" "wait 1" \
       "tap Режим" "wait 1.2" "tap Быстрое чтение" "wait 1.5" "screen $T/16-rsvp-start" \
       "tap С текущей страницы" "wait 2" "screen $T/17-rsvp" "tap Закрыть" "wait 1.2"
  # Читалка открыта со страницы книги: «‹ Книги» возвращает на неё, «Назад» — в библиотеку
  step "tapxy 201 87" "wait 1" "tap Книги" "wait 2" "tap Назад" "wait 1.5" \
       "tap Подписки" "wait 1.5" "screen $T/18-subscriptions" \
       "tap Закладки" "wait 1.5" "screen $T/19-bookmarks" \
       "tap Профиль" "wait 1.5" "screen $T/20-profile" \
       "tap Оформление" "wait 1.5" "screen $T/21-appearance" "tap Назад" "wait 1.2"
  step "tap Статистика" "wait 1.2" "screen $T/22-statistics" "tap Общее" "wait 1" \
       "tap Имя и аватарка" "wait 1.5" "screen $T/23-name" "tap Готово" "wait 1.2" \
       "tap Озвучка" "wait 1.5" "screen $T/24-narration" \
       "tap Сменить" "wait 1.5" "screen $T/25-voices" "tap Закрыть" "wait 1.2" "tap Назад" "wait 1.2" \
       "tap Резервная копия" "wait 1.5" "screen $T/26-backup" "tap Назад" "wait 1.2" \
       "tap Место на iPhone" "wait 2" "screen $T/27-storage" "tap Назад" "wait 1.2" \
       "tap Помощник, не подключён" "wait 1.5" "screen $T/28-assistant-connection" "tap Назад" "wait 1.2" \
       "tap Помощник" "wait 1.2" "screen $T/29-assistant" "tap Общее" "wait 1" \
       "tap Библиотека" "wait 1.5"
}

first=1
for theme in $THEMES; do
  # Тема меняется не сразу: раньше первый тёмный кадр иногда выходил светлым
  [ $first = 1 ] || { xcrun simctl ui $UDID appearance $theme; step "wait 4"; }
  first=0
  pass $theme
done

$HERE/drive quit > /dev/null
wait $RUNNER 2>/dev/null
xcrun simctl ui $UDID appearance light
xcrun simctl status_bar $UDID clear
xcrun simctl shutdown $UDID

count=0
for theme in $THEMES; do count=$((count + $(ls $OUT/$theme/*.controls.txt 2>/dev/null | wc -l))); done
want=$((29 * ${#THEMES}))
echo "Экранов снято: $count из $want"
if [ -s $FAILS ]; then echo "Шаги с ошибками ($FAILS):"; cat $FAILS; exit 1; fi
[ "$count" = "$want" ] || exit 1
