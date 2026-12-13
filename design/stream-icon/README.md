# Иконка Stream — «Кораблик»

Вариант 4 с холста дизайнера «Иконка: Stream — поток (10 вариантов)»: https://claude.ai/artifact/45Waa5bkR7DyWpYwVqSBbu
Кораблик из страницы плывёт по строкам текста.

- `boat-light.svg`, `boat-dark.svg`, `boat-tinted.svg` — исходники 1024×1024 (светлая, тёмная, тонированная).
- PNG для Xcode (`myProject/Assets.xcassets/AppIcon.appiconset/`) сделаны так:

```
magick -density 288 MSVG:boat-light.svg -resize 1024x1024 -background '#2149C2' -flatten -alpha off PNG24:AppIcon-light.png
magick -density 288 MSVG:boat-dark.svg -resize 1024x1024 -background '#0F1013' -flatten -alpha off PNG24:AppIcon-dark.png
magick -density 288 MSVG:boat-tinted.svg -resize 1024x1024 -background black -flatten -alpha off -colorspace Gray -define png:color-type=0 AppIcon-tinted.png
```

Тонированная — серая: цвет iOS накладывает сам. Без прозрачности (App Store не принимает иконку с альфа-каналом).
