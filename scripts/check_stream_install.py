#!/usr/bin/env python3
"""Можно ли ставить этот .app на iPhone: Stream — только из ветки stream без незакоммиченных правок.

Правило — CLAUDE.md, «Stream: завершение задачи и установка на iPhone». LexiStream и WordLearner не ограничены.
Ветка и правки смотрятся в той рабочей копии, где собран .app, а не в текущей папке.

  check_stream_install.py /полный/путь/myProject.app   проверить вручную (так делает навык /install)
  check_stream_install.py --hook                       вход PreToolUse hook на stdin (.claude/hooks/stream-install-guard.sh)

Код 0 — можно, 2 — нельзя (причина в stderr).
Пробная версия, только если пользователь сам попросил поставить из этой ветки: STREAM_TRIAL_BRANCH=<ветка> перед командой.
"""
import json
import os
import plistlib
import re
import subprocess
import sys

STREAM_ID = "com.personalteam.stream"
TRIAL = "STREAM_TRIAL_BRANCH"
FULL_PATH = ("Передай явный полный путь к .app, без переменных, ~ и *: "
             "xcrun devicectl device install app --device <id> /полный/путь/myProject.app")

# Перед настоящей командой могут стоять слова оболочки и команды-обёртки
KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "time"}
WRAPPERS = {"env", "sudo", "command", "exec", "nohup", "timeout", "gtimeout", "caffeinate", "nice", "arch", "xargs", "script"}
SHELLS = {"bash", "sh", "zsh", "eval"}
VALUE_OPTIONS = {"-d", "--device", "-t", "--timeout", "-j", "--json-output", "-l", "--log-output", "--columns"}


class Blocked(Exception):
    pass


class Word:
    def __init__(self):
        self.text = ""
        self.dynamic = False  # есть $переменная, $(…), * или ~ — настоящий текст заранее не известен


# MARK: - Разбор команды

def substitution_end(s, i):
    """Конец $(…): i — сразу после открывающей скобки"""
    depth, quote = 1, None
    while i < len(s):
        c = s[i]
        if c == "\\" and quote != "'":
            i += 1
        elif quote:
            if c == quote:
                quote = None
        elif c in "'\"":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    raise ValueError("незакрытая $(")


def split_commands(s):
    """Простые команды (списки слов) из текста для bash; тексты в кавычках и heredoc командами не считаются"""
    commands, words, word = [], [], None
    heredocs, skip_next = [], None  # skip_next: слово после > или << — не аргумент
    i = 0

    def end_word():
        nonlocal word, skip_next
        if word is None:
            return
        if skip_next == "heredoc":
            heredocs.append((word.text, list(words)))
        elif skip_next is None:
            words.append(word)
        word, skip_next = None, None

    def end_command():
        nonlocal words
        end_word()
        if words:
            commands.append(words)
        words = []

    def expansion(i):
        """$… или `…` на месте i: вложенные команды разбираются отдельно; возвращает место после"""
        word.dynamic = True
        if s[i] == "`":
            end = s.index("`", i + 1)
            commands.extend(split_commands(s[i + 1:end]))
            return end + 1
        if s.startswith("$(", i) and not s.startswith("$((", i):
            end = substitution_end(s, i + 2)
            commands.extend(split_commands(s[i + 2:end]))
            return end + 1
        word.text += "$"
        return i + 1

    while i < len(s):
        c = s[i]
        if s.startswith("\\\n", i):
            i += 2  # перенос длинной команды
        elif c == "\n":
            end_command()
            i += 1
            for mark, owner in heredocs:
                body = []
                while i < len(s):
                    end = s.find("\n", i)
                    line = s[i:] if end < 0 else s[i:end]
                    i = len(s) if end < 0 else end + 1
                    if line.strip() == mark:
                        break
                    body.append(line)
                if any(os.path.basename(w.text) in SHELLS for w in owner):
                    commands.extend(split_commands("\n".join(body)))
            heredocs.clear()
        elif c in " \t\r":
            end_word()
            i += 1
        elif c == "#" and word is None:
            while i < len(s) and s[i] != "\n":
                i += 1
        elif c in "<>" or s.startswith("&>", i):
            if word is not None and word.text.isdigit():
                word = None  # номер потока: 2>
            end_word()
            if s.startswith("<<<", i):
                i, skip_next = i + 3, "file"
            elif s.startswith("<<", i):
                i, skip_next = i + (3 if s.startswith("<<-", i) else 2), "heredoc"
            elif s.startswith(("<(", ">("), i):
                end = substitution_end(s, i + 2)
                commands.extend(split_commands(s[i + 2:end]))
                word = Word()
                word.dynamic = True
                i = end + 1
            else:
                while i < len(s) and s[i] in "<>&|":
                    i += 1
                skip_next = "file"
        elif c in ";&|()":
            end_command()
            i += 1
        else:
            if word is None:
                word = Word()
                if c == "~":
                    word.dynamic = True
            if c == "\\":
                word.text += s[i + 1:i + 2]
                i += 2
            elif c == "'":
                end = s.index("'", i + 1)
                word.text += s[i + 1:end]
                i = end + 1
            elif c == '"':
                i += 1
                while s[i] != '"':
                    if s[i] == "\\" and s[i + 1] in '"\\$`\n':
                        word.text += "" if s[i + 1] == "\n" else s[i + 1]
                        i += 2
                    elif s[i] in "$`":
                        i = expansion(i)
                    else:
                        word.text += s[i]
                        i += 1
                i += 1
            elif c in "$`":
                i = expansion(i)
            else:
                if c in "*?[":
                    word.dynamic = True
                word.text += c
                i += 1
    end_command()
    return commands


def installs(command):
    """Установки на устройство в тексте команды: [(путь или None, ветка из STREAM_TRIAL_BRANCH или None)]"""
    found = []
    for words in split_commands(command):
        start, trial = 0, None
        while start < len(words):
            text = words[start].text
            if re.match(r"[A-Za-z_]\w*=", text):
                if text.startswith(TRIAL + "="):
                    trial = None if words[start].dynamic else text.split("=", 1)[1]
            elif text not in KEYWORDS:
                break
            start += 1
        words = words[start:]
        if not words:
            continue
        name = os.path.basename(words[0].text)
        if name in SHELLS or name in WRAPPERS:
            for w in words[1:]:
                if "devicectl" in w.text and re.search(r"\s", w.text):  # bash -c "…"
                    found += [(path, inner or trial) for path, inner in installs(w.text)]
                elif w.text.startswith(TRIAL + "=") and not w.dynamic:  # env STREAM_TRIAL_BRANCH=… xcrun …
                    trial = w.text.split("=", 1)[1]
        elif name not in ("xcrun", "devicectl"):
            continue
        tool = next((n for n, w in enumerate(words) if os.path.basename(w.text) == "devicectl"), None)
        if tool is None:
            continue
        args = words[tool + 1:]
        texts = [w.text for w in args]
        at = next((n for n in range(len(texts) - 1) if texts[n:n + 2] == ["install", "app"]), None)
        if at is None or "--help" in texts or "-h" in texts:
            continue
        paths, n = [], at + 2
        while n < len(args):
            if texts[n] in VALUE_OPTIONS:
                n += 1
            elif not texts[n].startswith("-"):
                paths.append(args[n])
            n += 1
        known = len(paths) == 1 and not paths[0].dynamic and os.path.isabs(paths[0].text)
        found.append((paths[0].text if known else None, trial))
    return found


# MARK: - Проверка приложения

def git(folder, *args):
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    run = subprocess.run(["git", "--no-optional-locks", "-C", folder, *args], capture_output=True, text=True, env=env)
    return run.stdout.rstrip("\n") if run.returncode == 0 else None


def working_copy(app):
    """Рабочая копия, где собран .app: Xcode пишет путь к проекту в info.plist папки DerivedData"""
    parts = os.path.realpath(app).split(os.sep)
    root = next((os.sep.join(parts[:n]) for n in range(len(parts) - 1, 0, -1) if parts[n:n + 2] == ["Build", "Products"]), None)
    if root is None:
        return None
    try:
        with open(os.path.join(root, "info.plist"), "rb") as f:
            folder = os.path.dirname(plistlib.load(f)["WorkspacePath"])
    except (OSError, KeyError, plistlib.InvalidFileException):
        folder = root  # info.plist нет — DerivedData может лежать внутри самой копии
    return git(folder, "rev-parse", "--show-toplevel") if os.path.isdir(folder) else None


def check(app, trial):
    """Сообщение для пробной версии или None; нельзя ставить — Blocked"""
    if app is None:
        raise Blocked(f"не удалось понять, какой .app ставится. {FULL_PATH}")
    try:
        with open(os.path.join(app, "Info.plist"), "rb") as f:
            bundle = plistlib.load(f)["CFBundleIdentifier"]
    except (OSError, KeyError, plistlib.InvalidFileException):
        raise Blocked(f"по пути {app} нет собранного приложения (не читается Info.plist). "
                      f"Сначала собери его отдельной командой. {FULL_PATH}")
    if bundle != STREAM_ID:
        return None
    top = working_copy(app)
    if top is None:
        raise Blocked(f"не удалось определить, из какой рабочей копии собран {app}. "
                      "Собери Stream в папке test-git-stream (ветка stream) с -derivedDataPath build/DerivedData и ставь оттуда.")
    branch = git(top, "branch", "--show-current")
    status = git(top, "status", "--porcelain")
    if branch is None or status is None:
        raise Blocked(f"git не ответил в {top}, ветка и правки неизвестны.")
    branch = branch or "HEAD"  # без ветки (detached HEAD)
    changes = status.splitlines()
    if trial == branch:
        dirty = f", незакоммиченных файлов: {len(changes)}" if changes else ""
        return f"Пробная версия Stream из ветки «{branch}»{dirty}: заменит на iPhone версию из stream"
    wrong_trial = f" В {TRIAL} указана «{trial}», а приложение собрано из «{branch}»." if trial else ""
    ask = (f"Только если пользователь сам попросил поставить из этой ветки: {TRIAL}={branch} перед командой установки. "
           "Сам этот признак не добавляй.")
    if branch != "stream":
        raise Blocked(f"Stream собран из ветки «{branch}» ({top}), а не из stream: установка заменит на iPhone версию "
                      f"с работой других чатов.{wrong_trial} Влей свою ветку в stream, собери и поставь из папки test-git-stream. {ask}")
    if changes:
        listing = "\n".join("  " + line for line in changes[:10]) + ("\n  …" if len(changes) > 10 else "")
        raise Blocked(f"в {top} есть незакоммиченные правки, они попадут в сборку:\n{listing}\n"
                      f"Свои — закоммить и собери заново. Чужие не трогай: спроси пользователя.{wrong_trial} {ask}")
    return None


def main():
    if sys.argv[1:] != ["--hook"]:
        if len(sys.argv) != 2:
            sys.exit(__doc__)
        note = check(os.path.abspath(sys.argv[1]), os.environ.get(TRIAL))
        print(note or "Можно ставить")
        return
    data = json.load(sys.stdin)
    command = data.get("tool_input", {}).get("command", "")
    try:
        found = installs(command)
    except (ValueError, IndexError):
        # Команда не разобралась: блокируется, только если похожа на установку
        if not re.search(r"devicectl\b[\s\S]*\binstall\s+app\b", command):
            return
        found = [(None, None)]
    notes = [note for note in (check(path, trial) for path, trial in found) if note]
    if notes:
        print(json.dumps({"systemMessage": "; ".join(notes)}, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except Blocked as reason:
        print(f"Установка на iPhone остановлена: {reason}", file=sys.stderr)
        sys.exit(2)
