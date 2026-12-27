#!/usr/bin/env python3
"""Два приложения из одного кода: LexiStream (ветка lexistream-dev) и Stream — читалка (ветка stream).

1. Оба приложения читают книги вслух (в Stream озвучка с 2026-12-16), поэтому приложение берёт Info.plist
   с фоновым звуком (UIBackgroundModes: audio — чтение при заблокированном экране). Проверяется по настройкам
   проекта (INFOPLIST_FILE приложения).
2. Info-Reader.plist — запасная копия Info.plist без фонового звука для сборки без озвучки (сейчас её не берёт
   ни одно приложение: лишний фоновый режим Apple отклоняет, правило 2.5.4). Обе копии совпадают во всём
   остальном — поменяли Info.plist, поменяйте и Info-Reader.plist.
3. Адрес ссылок (CFBundleURLSchemes) и общая папка (*.entitlements) совпадают с Shared/AppBrand.swift —
   иначе виджеты и Siri не откроют приложение или не увидят его книги.
4. Тексты разрешений iOS (камера, микрофон, распознавание речи, локальная сеть): одинаковые в Debug и Release,
   а в Stream у каждого есть английский перевод, и русский в InfoPlist.xcstrings — тот же, что в проекте."""
import json
import os
import plistlib
import re
import sys

with open("myProject/Info.plist", "rb") as f:
    full = plistlib.load(f)
with open("myProject/Info-Reader.plist", "rb") as f:
    reader = plistlib.load(f)
with open("Shared/AppBrand.swift", encoding="utf-8") as f:
    brand = f.read()
with open("myProject.xcodeproj/project.pbxproj", encoding="utf-8") as f:
    project = f.read()

errors = []
app_plists = sorted({m.strip('"') for m in re.findall(r'INFOPLIST_FILE = ("?myProject/[^";]+"?);', project)})
if app_plists != ["myProject/Info.plist"]:
    errors.append(f"приложение берёт {app_plists}, а нужен myProject/Info.plist — с фоновым звуком для чтения вслух")
if "audio" not in full.get("UIBackgroundModes", []):
    errors.append("в Info.plist нет UIBackgroundModes audio — книга не будет читаться с заблокированным экраном")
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

usage = {key: {value} for key, value in full.items() if key.endswith("UsageDescription")}
for key, value in re.findall(r'INFOPLIST_KEY_(\w+UsageDescription) = "([^"]*)";', project):
    usage.setdefault(key, set()).add(value)
for key, texts in sorted(usage.items()):
    if len(texts) > 1:
        errors.append(f"{key}: в настройках проекта разные тексты (Debug и Release)")
# Каталог есть только в Stream: у LexiStream английского интерфейса нет
if os.path.exists("myProject/InfoPlist.xcstrings"):
    with open("myProject/InfoPlist.xcstrings", encoding="utf-8") as f:
        strings = json.load(f)["strings"]
    for key in sorted(set(usage) | set(strings)):
        ru, en = (strings.get(key, {}).get("localizations", {}).get(language, {}).get("stringUnit", {}).get("value", "")
                  for language in ("ru", "en"))
        if {ru} != usage.get(key):
            errors.append(f"{key}: русский текст в InfoPlist.xcstrings не такой, как в проекте")
        if not en or re.search("[А-Яа-яЁё]", en):
            errors.append(f"{key}: в InfoPlist.xcstrings нет английского перевода")

for error in errors:
    print("ОШИБКА:", error)
print(f"Приложение берёт Info.plist с фоновым звуком; Info-Reader.plist совпадает с ним (кроме фонового звука); "
      f"адрес «{scheme}» и папка «{group}» — как в AppBrand; тексты разрешений: {len(usage)}"
      if not errors else f"Ошибок: {len(errors)}")
sys.exit(1 if errors else 0)
