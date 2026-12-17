#!/usr/bin/env python3
"""Схема базы (SwiftData) записана версиями: Shared/AppSchema.swift. Поменяли хранимые поля модели —
у людей в старой базе их нет: нужна новая версия схемы и шаг переноса, иначе обновление может не открыть базу.

Проверка сравнивает хранимые поля всех @Model в Shared/ со снимком scripts/schema.lock.json.
Снимки старых версий (Shared/AppSchemaV<N>.swift, классы внутри SchemaV<N>) не сверяются: они не меняются.
- Поля совпадают со снимком и версия в AppSchema.swift та же — всё в порядке.
- Поля изменились — ошибка. Если изменение намеренное: добавьте SchemaV<N+1> и шаг в AppSchemaMigrationPlan
  (или убедитесь, что хватает лёгкого переноса: новое поле со значением по умолчанию или необязательное),
  поднимите версию и обновите снимок: python3 scripts/check_schema.py --update
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOCK = ROOT / "scripts" / "schema.lock.json"
SCHEMA_FILE = ROOT / "Shared" / "AppSchema.swift"

# Поле с типом (`var a: Int = 0`) или без него (`var a = 0` — тогда в снимок идёт значение, по нему виден тип)
PROPERTY = re.compile(r"^(?:(?:public|private|internal|fileprivate)(?:\(set\))?\s+)*(var|let)\s+(\w+)\s*(?::\s*([^={]+?))?\s*(=.*)?$")
SNAPSHOT = re.compile(r"AppSchemaV\d+\.swift")


def model_files():
    return [p for p in sorted((ROOT / "Shared").glob("*.swift")) if not SNAPSHOT.fullmatch(p.name)]


def models(paths):
    result = {}
    for path in paths:
        lines = path.read_text(encoding="utf-8").splitlines()
        i = 0
        while i < len(lines):
            if lines[i].strip() != "@Model":
                i += 1
                continue
            j = i + 1
            while not re.search(r"\bclass\s+\w+", lines[j]):
                j += 1
            name = re.search(r"\bclass\s+(\w+)", lines[j]).group(1)
            depth = lines[j].count("{") - lines[j].count("}")
            fields, pending = [], []
            k = j + 1
            while depth > 0 and k < len(lines):
                raw = lines[k]
                code = re.sub(r"//.*", "", raw).strip()
                if depth == 1 and code:
                    if re.fullmatch(r"@\w+(\([^)]*\))?", code):
                        pending.append(code)
                    else:
                        attrs = re.findall(r"@\w+(?:\([^)]*\))?", code)
                        body = re.sub(r"@\w+(?:\([^)]*\))?\s*", "", code)
                        match = PROPERTY.match(body)
                        all_attrs = pending + attrs
                        is_computed = body.endswith("{") or (match and match.group(4) is None and "{" in body)
                        if match and not is_computed and not body.startswith("static") \
                                and not any(a.startswith("@Transient") for a in all_attrs) \
                                and (match.group(3) or match.group(4)):
                            kind = f": {match.group(3).strip()}" if match.group(3) else f" {match.group(4).strip()}"
                            fields.append(" ".join(all_attrs + [f"{match.group(2)}{kind}"]))
                        pending = []
                depth += raw.count("{") - raw.count("}")
                k += 1
            result[name] = fields
            i = k
    return result


def schema_version():
    """Самая новая версия из AppSchema.swift"""
    found = re.findall(r"Schema\.Version\((\d+),\s*(\d+),\s*(\d+)\)", SCHEMA_FILE.read_text(encoding="utf-8"))
    return ".".join(max(found, key=lambda v: tuple(map(int, v)))) if found else None


current = {"version": schema_version(), "models": models(model_files())}
if "--snapshot" in sys.argv:
    # Модели снимка старой версии: python3 scripts/check_schema.py --snapshot Shared/AppSchemaV1.swift
    print(json.dumps(models([ROOT / sys.argv[sys.argv.index("--snapshot") + 1]]), ensure_ascii=False, indent=2))
    sys.exit(0)
if "--update" in sys.argv:
    LOCK.write_text(json.dumps(current, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Снимок схемы обновлён: версия {current['version']}, моделей {len(current['models'])}")
    sys.exit(0)
if "--print" in sys.argv:
    print(json.dumps(current, ensure_ascii=False, indent=2))
    sys.exit(0)

lock = json.loads(LOCK.read_text(encoding="utf-8"))
errors = []
for name in sorted(set(lock["models"]) | set(current["models"])):
    old, new = lock["models"].get(name), current["models"].get(name)
    if old is None:
        errors.append(f"новая модель {name}")
    elif new is None:
        errors.append(f"модели {name} больше нет")
    elif old != new:
        added = [f for f in new if f not in old]
        removed = [f for f in old if f not in new]
        errors.append(f"поля {name} изменились: добавлено {added or '—'}, убрано {removed or '—'}")
if current["version"] != lock["version"] and not errors:
    errors.append(f"версия схемы {current['version']}, а в снимке {lock['version']} — обновите снимок (--update)")
if errors and current["version"] == lock["version"]:
    errors.append("версия схемы не поднята: добавьте SchemaV<N+1> и шаг переноса в Shared/AppSchema.swift, "
                  "затем python3 scripts/check_schema.py --update")
for error in errors:
    print("ОШИБКА:", error)
print(f"Схема базы: версия {current['version']}, моделей {len(current['models'])} — как в снимке" if not errors
      else f"Ошибок: {len(errors)}")
sys.exit(1 if errors else 0)
