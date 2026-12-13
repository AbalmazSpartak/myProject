#!/usr/bin/env python3
"""Английский интерфейс Stream: каталог строк myProject/Localizable.xcstrings (исходный язык — русский).

Русский текст в коде — ключ, английский перевод лежит в каталоге. В LexiStream каталог не попадает
в сборку (EXCLUDED_SOURCE_FILE_NAMES в ветке lexistream-dev) — там интерфейс только русский.

  python3 scripts/l10n_strings.py sync [DerivedData]  — добавить в каталог новые строки из последней сборки
                                                        (файлы *.stringsdata; по умолчанию сборка Stream)
  python3 scripts/l10n_strings.py import FILE.tsv     — вписать переводы: строки «русский<TAB>английский»
                                                        (\\n внутри строки — перенос)
  python3 scripts/l10n_strings.py missing             — строки без английского (TSV для перевода)
  python3 scripts/l10n_strings.py check               — проверка для run_tests: у всех строк есть перевод,
                                                        и в переводе те же %@ / %lld, что в русском
"""
import glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "myProject", "Localizable.xcstrings")
STREAM_DERIVED = os.path.join(os.path.dirname(ROOT), "test-git-stream", "build", "DerivedData")
# Экраны, которых в Stream нет: их строки не переводим
SKIP = ("Views/Community", "Views/Dictionary", "Views/MiniGames", "Views/Training",
        "DeveloperView", "TranslationReviewView", "KokoroCoreMLTestView", "DevAppearance")
CYRILLIC = re.compile("[А-Яа-яЁё]")
SPEC = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|f|\.\d+f|%)")


def load():
    if os.path.exists(CATALOG):
        return json.load(open(CATALOG, encoding="utf-8"))
    return {"sourceLanguage": "ru", "strings": {}, "version": "1.0"}


def save(cat):
    # Русский тоже вписан явно (значение = ключ): иначе русской таблицы в сборке нет (developmentRegion — en),
    # и iOS на русском телефоне берёт запасную английскую
    for key, entry in cat["strings"].items():
        entry.setdefault("localizations", {})["ru"] = {"stringUnit": {"state": "translated", "value": key}}
    text = json.dumps(cat, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
    open(CATALOG, "w", encoding="utf-8").write(text + "\n")


def english(entry):
    return entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value")


def sync(derived):
    cat = load()
    added = 0
    for path in glob.glob(os.path.join(derived, "Build", "Intermediates.noindex", "**", "*.stringsdata"), recursive=True):
        data = json.load(open(path, encoding="utf-8"))
        source = data.get("source", "")
        if any(s in source for s in SKIP):
            continue
        for table, items in data.get("tables", {}).items():
            if table != "Localizable":
                continue
            for item in items:
                key = item["key"]
                if CYRILLIC.search(key) and key not in cat["strings"]:
                    cat["strings"][key] = {}
                    added += 1
    save(cat)
    print(f"Новых строк: {added}, всего в каталоге: {len(cat['strings'])}")


def import_tsv(path):
    cat = load()
    done = 0
    for line in open(path, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line.strip() or "\t" not in line:
            continue
        ru, en = (part.replace("\\n", "\n") for part in line.split("\t", 1))
        cat["strings"].setdefault(ru, {}).setdefault("localizations", {})["en"] = {"stringUnit": {"state": "translated", "value": en}}
        done += 1
    save(cat)
    print(f"Переводов вписано: {done}")


def problems(cat):
    out = []
    for key, entry in sorted(cat["strings"].items()):
        en = english(entry)
        if not en:
            out.append((key, "нет перевода"))
        elif entry.get("localizations", {}).get("ru", {}).get("stringUnit", {}).get("value") != key:
            out.append((key, "нет русской строки — запустите sync или import, они её допишут"))
        elif sorted(SPEC.findall(key)) != sorted(SPEC.findall(en)):
            out.append((key, f"подстановки не совпадают: {en}"))
    return out


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "check"
    if cmd == "sync":
        sync(sys.argv[2] if len(sys.argv) > 2 else STREAM_DERIVED)
    elif cmd == "import":
        import_tsv(sys.argv[2])
    elif cmd == "missing":
        for key, entry in sorted(load()["strings"].items()):
            if not english(entry):
                print(key.replace("\n", "\\n") + "\t")
    elif cmd == "check":
        if not os.path.exists(CATALOG):
            print("Каталога строк нет — пропускаю"); return
        bad = problems(load())
        for key, why in bad:
            print(f"  «{key[:70]}» — {why}")
        if bad:
            print(f"Ошибок в переводах: {len(bad)}. Перевести: python3 scripts/l10n_strings.py missing")
            sys.exit(1)
        print(f"Английский интерфейс: все {len(load()['strings'])} строк переведены")
    else:
        print(__doc__); sys.exit(2)


if __name__ == "__main__":
    main()
