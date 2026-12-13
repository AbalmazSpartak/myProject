#!/usr/bin/env python3
"""Два приложения из одного кода: LexiStream (ветка lexistream-dev) и Stream — только читалка (ветка stream).

1. Stream берёт свой Info-Reader.plist — копию Info.plist без фонового звука (UIBackgroundModes: чтения вслух
   в Stream нет, а лишний фоновый режим Apple отклоняет, правило 2.5.4). Обе копии совпадают во всём остальном —
   поменяли Info.plist, поменяйте и Info-Reader.plist.
2. Адрес ссылок (CFBundleURLSchemes) и общая папка (*.entitlements) совпадают с Shared/AppBrand.swift —
   иначе виджеты и Siri не откроют приложение или не увидят его книги."""
import plistlib
import re
import sys

with open("myProject/Info.plist", "rb") as f:
    full = plistlib.load(f)
with open("myProject/Info-Reader.plist", "rb") as f:
    reader = plistlib.load(f)
with open("Shared/AppBrand.swift", encoding="utf-8") as f:
    brand = f.read()

errors = []
if "UIBackgroundModes" in reader:
    errors.append("в Info-Reader.plist есть UIBackgroundModes — у Stream фонового звука быть не должно")
schemes = [s for t in full.get("CFBundleURLTypes", []) for s in t.get("CFBundleURLSchemes", [])]
full.pop("UIBackgroundModes", None)
reader.pop("UIBackgroundModes", None)
for key in sorted(set(full) | set(reader)):
    if full.get(key) != reader.get(key):
        errors.append(f"ключ {key} в Info.plist и Info-Reader.plist различается")


def brand_value(name):
    match = re.search(rf'static let {name} = "([^"]+)"', brand)
    return match.group(1) if match else None


scheme = brand_value("urlScheme")
if schemes != [scheme]:
    errors.append(f"адрес ссылок в Info.plist {schemes}, а в AppBrand.urlScheme «{scheme}»")
group = brand_value("appGroupID")
for path in ("myProject/myProject.entitlements", "WordWidget/WordWidget.entitlements"):
    with open(path, "rb") as f:
        groups = plistlib.load(f).get("com.apple.security.application-groups", [])
    if groups != [group]:
        errors.append(f"общая папка в {path} {groups}, а в AppBrand.appGroupID «{group}»")

for error in errors:
    print("ОШИБКА:", error)
print(f"Info.plist и Info-Reader.plist совпадают (кроме фонового звука), адрес «{scheme}» и папка «{group}» — как в AppBrand"
      if not errors else f"Ошибок: {len(errors)}")
sys.exit(1 if errors else 0)
