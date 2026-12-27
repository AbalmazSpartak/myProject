#!/usr/bin/env python3
"""Проверка очереди и сборки Stream (stream_lock.py, checked_build.sh, wait_iphone.sh, deliver_stream.sh)
во временном репозитории, с поддельными xcodebuild и xcrun: ничего не собирает и на телефон не ставит."""
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
failed = 0

XCODEBUILD = """#!/bin/bash
echo "$@" >> "$FAKE/builds"
[ -n "${FAKE_LINES:-}" ] && printf "$FAKE_LINES"
exit ${FAKE_CODE:-0}
"""
XCRUN = """#!/bin/bash
case "$*" in
  *lockState*) echo "• passcodeRequired: $(cat "$FAKE/locked")" ;;
  *"install app"*) echo "$@" >> "$FAKE/installs"; exit "${FAKE_INSTALL:-0}" ;;
esac
"""


def check(name, ok, run=None):
    global failed
    if not ok:
        failed += 1
        print(f"ОШИБКА: {name}" + (f": код {run.returncode}\n{run.stdout}{run.stderr}" if run else ""))
    elif "-v" in sys.argv:
        print(f"ok   {name}")


def write(path, text, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(path, mode)


with tempfile.TemporaryDirectory() as root:
    root = os.path.realpath(root)
    main, stream, fake = (os.path.join(root, n) for n in ("основная", "test-git-stream", "fake"))
    env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "FAKE_", "STREAM_"))}
    env.update(PATH=f"{fake}/bin:{env['PATH']}", FAKE=fake, BUILD_LOG_DIR=f"{root}/новая/журналы", MIN_FREE_GB="0", PHONE_WAIT="0",
               GIT_CONFIG_GLOBAL="/dev/null", GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
    write(f"{fake}/bin/xcodebuild", XCODEBUILD, 0o755)
    write(f"{fake}/bin/xcrun", XCRUN, 0o755)
    write(f"{fake}/locked", "false")

    def run(*args, cwd=stream, **extra):
        return subprocess.run(args, cwd=cwd, env={**env, **extra}, capture_output=True, text=True)

    def git(*args, cwd=main):
        result = run("git", *args, cwd=cwd)
        if result.returncode:
            raise SystemExit(f"git {args}: {result.stderr}")
        return result.stdout.strip()

    os.makedirs(main)
    git("init", "-q", "-b", "dev")
    write(f"{main}/.gitignore", "build/\n__pycache__/\n")
    for name in ("stream_lock.py", "checked_build.sh", "wait_iphone.sh", "deliver_stream.sh", "check_stream_install.py"):
        os.makedirs(f"{main}/scripts", exist_ok=True)
        shutil.copy2(f"{SCRIPTS}/{name}", f"{main}/scripts/{name}")
    git("add", ".")
    git("commit", "-qm", "t")
    git("init", "-q", "--bare", f"{root}/origin.git")
    git("remote", "add", "origin", f"{root}/origin.git")
    git("worktree", "add", "-q", "-b", "stream", stream)
    git("push", "-q", "origin", "stream")

    # Очередь
    lock = lambda *args, cwd=main: run("python3", "scripts/stream_lock.py", *args, cwd=cwd)
    first = lock("take", "чат А", "--wait", "0")
    key = first.stdout.strip()
    check("взять", first.returncode == 0 and len(key) == 8, first)
    second = lock("take", "чат Б", "--wait", "0", cwd=stream)
    check("занято, видно из другого worktree", second.returncode == 1 and not second.stdout and "чат А, ветка dev" in second.stderr, second)
    wrong = lock("release", "00000000", cwd=stream)
    check("чужую не снять", wrong.returncode == 1 and "чат А" in lock("status").stdout, wrong)
    check("ключ не показывается", key not in lock("status").stdout + second.stderr + wrong.stderr)
    waiting = subprocess.Popen(["python3", "scripts/stream_lock.py", "take", "чат В", "--wait", "20"], cwd=stream, env=env,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    waiting.stderr.readline()  # уже ждёт
    own = lock("release", key)
    check("снять свою", own.returncode == 0, own)
    key = waiting.communicate()[0].strip()
    check("дождался освобождения", waiting.returncode == 0 and "чат В" in lock("status").stdout)
    lock("release", key, cwd=stream)
    check("свободно", "свободна" in lock("status").stdout)
    rivals = [subprocess.Popen(["python3", "scripts/stream_lock.py", "take", f"чат {n}", "--wait", "0"], cwd=(main, stream)[n % 2],
                               env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) for n in range(16)]
    keys = [k for k in (p.communicate()[0].strip() for p in rivals) if k]
    check(f"одновременно 16 процессов — один победитель (вышло {len(keys)})", len(keys) == 1)
    lock("release", keys[0])
    check("черновиков не осталось", not [n for n in os.listdir(f"{main}/.git") if n.startswith("stream-queue")])
    lock_file = f"{main}/.git/stream-queue.json"
    lock("take", "забытый")
    with open(lock_file) as f:
        old = json.load(f)
    write(lock_file, json.dumps({**old, "time": old["time"] - 3 * 3600}))
    late = lock("take", "чат Г", "--wait", "0")
    check("забытая не ломается сама, виден возраст", late.returncode == 1 and "3 ч 0 мин" in late.stderr, late)
    check("снять с разрешения", lock("release", "--force").returncode == 0 and not os.path.exists(lock_file))

    # Сборка
    good = "SwiftCompile normal\\n** BUILD SUCCEEDED **\\n"
    build = lambda *args, **extra: run("./scripts/checked_build.sh", "проба", *args, "build", **extra)
    logs = env["BUILD_LOG_DIR"]
    bad = build(FAKE_LINES="a.swift:1: error: нет\\n** BUILD FAILED **\\n", FAKE_CODE="65")
    check("код ошибки xcodebuild не теряется", bad.returncode == 65 and "error: нет" in bad.stdout, bad)
    odd = build(FAKE_LINES="ничего\\n")
    check("код 0 без BUILD SUCCEEDED — ошибка", odd.returncode == 1, odd)
    done = build(FAKE_LINES=good)
    check("удачная сборка", done.returncode == 0 and "SwiftCompile: 1" in done.stdout, done)
    check("у каждого запуска свой журнал", len(os.listdir(logs)) == 3)
    empty = build(FAKE_LINES="** BUILD SUCCEEDED **\\n")
    check("ничего не скомпилировано — код 3", empty.returncode == 3, empty)
    full = build(MIN_FREE_GB="999999")
    check("мало места — код 4", full.returncode == 4 and len(os.listdir(logs)) == 4, full)

    # Доставка
    app = f"{stream}/build/DerivedData/Build/Products/Debug-iphoneos/myProject.app"
    os.makedirs(app)
    with open(f"{app}/Info.plist", "wb") as f:
        plistlib.dump({"CFBundleIdentifier": "com.personalteam.stream"}, f)
    count = lambda name: len(open(f"{fake}/{name}").readlines()) if os.path.exists(f"{fake}/{name}") else 0
    deliver = lambda **extra: run("./scripts/deliver_stream.sh", **{"FAKE_LINES": good, **extra})
    free = lambda: not os.path.exists(lock_file)
    builds = count("builds")
    write(f"{fake}/locked", "true")
    locked = deliver()
    check("телефон заблокирован — не ставит", locked.returncode == 1 and count("installs") == 0 and count("builds") == builds and free(), locked)
    write(f"{fake}/locked", "false")
    broken = deliver(FAKE_CODE="65")
    check("сборка не прошла — не ставит", broken.returncode == 65 and count("installs") == 0 and free(), broken)
    ready = deliver()
    check("пересобрал и поставил", ready.returncode == 0 and count("installs") == 1 and free(), ready)
    builds = count("builds")
    again = deliver()
    check("сборка свежая — без пересборки", again.returncode == 0 and count("builds") == builds and count("installs") == 2, again)
    git("commit", "-q", "--allow-empty", "-m", "дальше", cwd=stream)
    unpushed = deliver()
    check("stream не отправлен — не ставит", unpushed.returncode == 1 and count("installs") == 2 and free(), unpushed)
    git("push", "-q", "origin", "stream", cwd=stream)
    moved = deliver(FAKE_LINES="** BUILD SUCCEEDED **\\n")
    check("stream ушёл вперёд — пересобрал (код Swift тот же)", moved.returncode == 0 and count("builds") == builds + 1 and count("installs") == 3, moved)
    refused = deliver(FAKE_INSTALL="1")
    check("ошибка установки видна", refused.returncode == 1 and "Установка не прошла" in refused.stdout and free(), refused)
    write(f"{stream}/чужое.swift", "")
    dirty = deliver()
    check("чужие правки — не ставит", dirty.returncode == 1 and count("installs") == 4 and free(), dirty)

print(f"Очередь и сборка Stream: {'есть ошибки' if failed else 'все случаи прошли'}")
sys.exit(1 if failed else 0)
