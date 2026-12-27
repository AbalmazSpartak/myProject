#!/usr/bin/env python3
"""Проверка защиты установки Stream (.claude/hooks/stream-install-guard.sh) на временных копиях и поддельных .app.
Ничего не ставит: hook получает только текст команды."""
import json
import os
import plistlib
import subprocess
import sys
import tempfile

HOOK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../.claude/hooks/stream-install-guard.sh")
INSTALL = "xcrun devicectl device install app --device 0000-TEST "
failed = 0


def git(folder, *args):
    subprocess.run(["git", "-C", folder, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", *args],
                   check=True, capture_output=True)


def make_app(derived, bundle, project=None):
    app = os.path.join(derived, "Build/Products/Debug-iphoneos/myProject.app")
    os.makedirs(app)
    with open(os.path.join(app, "Info.plist"), "wb") as f:
        plistlib.dump({"CFBundleIdentifier": bundle}, f)
    if project:
        with open(os.path.join(derived, "info.plist"), "wb") as f:
            plistlib.dump({"WorkspacePath": os.path.join(project, "myProject.xcodeproj")}, f)
    return app


def make_copy(root, name, branch, bundle="com.personalteam.stream", dirty=False):
    folder = os.path.join(root, name)
    os.makedirs(folder)
    git(folder, "init", "-q", "-b", branch)
    with open(os.path.join(folder, ".gitignore"), "w") as f:
        f.write("build/\n")
    git(folder, "add", ".")
    git(folder, "commit", "-qm", "t")
    if dirty:
        open(os.path.join(folder, "чужое.swift"), "w").close()
    return make_app(os.path.join(folder, "build/DerivedData"), bundle, folder)


def expect(name, command, blocked, cwd):
    """blocked: None — пропуск; текст — блок, и причина содержит этот текст"""
    global failed
    data = json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash", "cwd": cwd, "tool_input": {"command": command}})
    run = subprocess.run([HOOK], input=data, capture_output=True, text=True, cwd=cwd)
    ok = run.returncode == 0 and not run.stderr if blocked is None else run.returncode == 2 and blocked in run.stderr
    if not ok:
        failed += 1
        print(f"ОШИБКА: {name}: код {run.returncode}\n{run.stdout}{run.stderr}")
    elif "-v" in sys.argv:
        print(f"ok   {'пропуск' if blocked is None else 'блок   '}  {name}")
    return run


with tempfile.TemporaryDirectory() as root:
    clean = make_copy(root, "чистая копия", "stream")
    dirty = make_copy(root, "dirty", "stream", dirty=True)
    other = make_copy(root, "other", "проба")
    lexi = make_copy(root, "lexi", "lexistream-dev", "com.personalteam.lexistream", dirty=True)
    outside = make_app(os.path.join(root, "DD-other"), "com.personalteam.stream", os.path.join(root, "other"))
    orphan = make_app(os.path.join(root, "DD-orphan"), "com.personalteam.stream")
    q = lambda path: f"'{path}'"

    expect("Stream из stream, чисто", INSTALL + q(clean), None, root)
    expect("Stream из stream с правками", INSTALL + q(dirty), "незакоммиченные правки", root)
    expect("Stream из другой ветки", INSTALL + q(other), "из ветки «проба»", root)
    run = expect("другая ветка с разрешением", "STREAM_TRIAL_BRANCH=проба " + INSTALL + q(other), None, root)
    if "Пробная версия" not in run.stdout:
        failed += 1
        print("ОШИБКА: нет сообщения о пробной версии")
    expect("разрешение на другую ветку не подходит", "STREAM_TRIAL_BRANCH=другая " + INSTALL + q(other), "указана «другая»", root)
    expect("разрешение у соседней команды не действует", "STREAM_TRIAL_BRANCH=проба true; " + INSTALL + q(other), "из ветки", root)
    expect("stream с правками с разрешением", "STREAM_TRIAL_BRANCH=stream " + INSTALL + q(dirty), None, root)
    expect("LexiStream", INSTALL + q(lexi), None, root)
    expect("путь в переменной", f"APP={q(clean)}\n" + INSTALL + '"$APP"', "полный путь", root)
    expect("относительный путь", INSTALL + "build/myProject.app", "полный путь", root)
    expect("путь со звёздочкой", INSTALL + root + "/*/myProject.app", "полный путь", root)
    expect(".app нет", INSTALL + "/нет/myProject.app", "нет собранного приложения", root)
    expect("копия неизвестна", INSTALL + q(orphan), "из какой рабочей копии", root)
    expect("текущая папка — чистый stream, .app из другой ветки", INSTALL + q(other), "из ветки", os.path.join(root, "чистая копия"))
    expect("DerivedData вне копии", INSTALL + q(outside), "из ветки «проба»", root)
    expect("в цепочке, с конвейером", f"cd /tmp && {INSTALL}{q(other)} 2>&1 | tail -3", "из ветки", root)
    expect("в цепочке, чисто", f"cd /tmp && {INSTALL}{q(clean)} 2>&1 | tail -3", None, root)
    expect("внутри bash -c", f'bash -c "{INSTALL}{q(other)}"', "из ветки", root)
    expect("внутри $(…)", f"OUT=$({INSTALL}{q(other)})", "из ветки", root)
    expect("с переносом строки", INSTALL + "\\\n  " + q(other), "из ветки", root)
    expect("посторонняя команда", "ls -la && git status", None, root)
    expect("другая команда devicectl", "xcrun devicectl device info lockState --device X", None, root)
    expect("симулятор", "xcrun simctl install booted " + q(other), None, root)
    expect("поиск по тексту", "grep -rn 'devicectl device install app' .", None, root)
    expect("текст коммита в heredoc", "git commit -F - <<'E'\nxcrun devicectl device install app $APP\nE", None, root)

print(f"Защита установки Stream: {'есть ошибки' if failed else 'все случаи прошли'}")
sys.exit(1 if failed else 0)
