#!/usr/bin/env python3
"""Выпуск-читалка (сборка Release) берёт свой Info-Reader.plist — копию Info.plist без фонового звука
(UIBackgroundModes: чтения вслух в выпуске нет, а лишний фоновый режим Apple отклоняет, правило 2.5.4).
Проверка: обе копии совпадают во всём остальном — поменяли Info.plist, поменяйте и Info-Reader.plist."""
import plistlib
import sys

with open("myProject/Info.plist", "rb") as f:
    full = plistlib.load(f)
with open("myProject/Info-Reader.plist", "rb") as f:
    reader = plistlib.load(f)

errors = []
if "UIBackgroundModes" in reader:
    errors.append("в Info-Reader.plist есть UIBackgroundModes — у выпуска-читалки фонового звука быть не должно")
full.pop("UIBackgroundModes", None)
reader.pop("UIBackgroundModes", None)
for key in sorted(set(full) | set(reader)):
    if full.get(key) != reader.get(key):
        errors.append(f"ключ {key} в Info.plist и Info-Reader.plist различается")

for error in errors:
    print("ОШИБКА:", error)
print("Info.plist и Info-Reader.plist совпадают (кроме фонового звука)" if not errors else f"Ошибок: {len(errors)}")
sys.exit(1 if errors else 0)
