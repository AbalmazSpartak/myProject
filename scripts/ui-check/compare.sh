#!/bin/zsh
# Сравнить два прохода run.sh: ничего ли не пропало и что изменилось.
#
#   ./scripts/ui-check/compare.sh build/ui-check/classic build/ui-check/glass
#
# Для каждого экрана (light/dark): управление из A, которого нет в B, — ПРОПАЛО (выход 1); новое в B — для сведения.
# Плюс доля отличающихся пикселей (ImageMagick, допуск 4%): «Классический» до и после этапа должен совпасть почти до пикселя,
# а у «Стекла» отличия ожидаемы — их смотрят глазами. Экраны с движением (автопрокрутка, плеер) дают небольшие отличия сами.
set -u
A=${1:?папка A}; B=${2:?папка B}
missing=0
for a in $A/*/*.controls.txt; do
  rel=${a#$A/}; name=${rel%.controls.txt}; b=$B/$rel
  if [ ! -f "$b" ]; then echo "НЕТ ЭКРАНА  $name"; missing=1; continue; fi
  gone=$(comm -23 <(sort "$a") <(sort "$b"))
  added=$(comm -13 <(sort "$a") <(sort "$b"))
  diff=""
  if command -v magick > /dev/null && [ -f "$A/$name.png" ] && [ -f "$B/$name.png" ]; then
    px=$(magick compare -metric AE -fuzz 4% "$A/$name.png" "$B/$name.png" null: 2>&1 | cut -d' ' -f1)
    total=$(magick identify -format '%[fx:w*h]' "$A/$name.png")
    diff=$(python3 -c "print(f'{100*float(\"$px\")/float(\"$total\"):.1f}% пикселей')" 2>/dev/null)
  fi
  if [ -n "$gone" ]; then
    missing=1
    echo "ПРОПАЛО     $name  ($diff)"; print -r -- "$gone" | sed 's/^/              − /'
  else
    echo "ок          $name  ($diff)"
  fi
  [ -n "$added" ] && print -r -- "$added" | sed 's/^/              + /'
done
if [ $missing = 1 ]; then echo "Есть пропавшее управление — этап не готов"; exit 1; fi
echo "Всё управление на месте"
