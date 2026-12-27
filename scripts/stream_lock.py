#!/usr/bin/env python3
"""Очередь между чатами: слияние в stream, push, сборка в test-git-stream и установка на iPhone — по одному.

  stream_lock.py take "<чат или задача>" [--wait секунд]   взять; ключ печатается в stdout. Код 1 — занято
  stream_lock.py release <ключ>                            снять свою. Код 1 — ключ не подходит
  stream_lock.py status                                    кто держит и как давно
  stream_lock.py release --force                           снять чужую — только если пользователь разрешил

Файл лежит в общей папке .git, поэтому виден из всех worktree. Владельца определяет ключ, а не PID:
каждая команда Bash у Claude — отдельный процесс. Сама блокировка никогда не устаревает.
"""
import argparse
import json
import os
import secrets
import subprocess
import sys
import time


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout.strip()


def lock_path():
    return os.path.join(git("rev-parse", "--path-format=absolute", "--git-common-dir"), "stream-queue.json")


def read(path):
    """Запись о владельце; None — свободно"""
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return None
    except ValueError:
        return {}


def describe(owner):
    if "time" not in owner:
        return "Очередь занята, но запись о владельце не читается"
    minutes = int(time.time() - owner["time"]) // 60
    age = f"{minutes // 60} ч {minutes % 60} мин" if minutes >= 60 else f"{minutes} мин"
    since = time.strftime("%d.%m %H:%M", time.localtime(owner["time"]))
    return f"Очередь держит: {owner['who']}, ветка {owner['branch']}, папка {owner['folder']}, с {since} ({age})"


def take(path, who, wait):
    key = secrets.token_hex(4)
    owner = {"key": key, "who": who, "branch": git("branch", "--show-current") or "без ветки",
             "folder": git("rev-parse", "--show-toplevel"), "time": time.time()}
    deadline = time.monotonic() + wait
    draft = f"{path}.{key}"
    told = False
    try:
        while True:
            owner["time"] = time.time()
            with open(draft, "w", encoding="utf-8") as f:
                json.dump(owner, f, ensure_ascii=False)
            try:
                os.link(draft, path)  # атомарно: файл появляется сразу с содержимым и только у одного
                print("Очередь взята. Ключ для снятия:", file=sys.stderr, flush=True)
                print(key)
                return 0
            except FileExistsError:
                holder = read(path)
            if holder is None:
                continue  # как раз освободилась
            left = deadline - time.monotonic()
            if left <= 0:
                print(f"{describe(holder)}. Не дождались. Сам не снимай: скажи пользователю, кто держит и как давно, и спроси.",
                      file=sys.stderr)
                return 1
            if not told:
                print(f"{describe(holder)}. Жду до {int(left)} с.", file=sys.stderr, flush=True)
                told = True
            time.sleep(min(2, left))
    finally:
        if os.path.exists(draft):
            os.unlink(draft)


def release(path, key, force):
    holder = read(path)
    if holder is None:
        print("Очередь и так свободна", file=sys.stderr)
        return 0 if force else 1
    if not force and holder.get("key") != key:
        print(f"Ключ не подходит, очередь не снята. {describe(holder)}", file=sys.stderr)
        return 1
    os.unlink(path)
    print("Очередь снята")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("take")
    p.add_argument("who")
    p.add_argument("--wait", type=float, default=540)
    p = commands.add_parser("release")
    p.add_argument("key", nargs="?")
    p.add_argument("--force", action="store_true")
    commands.add_parser("status")
    args = parser.parse_args()
    path = lock_path()
    if args.command == "take":
        return take(path, args.who, args.wait)
    if args.command == "release":
        if bool(args.key) == args.force:
            parser.error("нужен ключ или --force")
        return release(path, args.key, args.force)
    holder = read(path)
    print("Очередь свободна" if holder is None else describe(holder))
    return 0


if __name__ == "__main__":
    sys.exit(main())
