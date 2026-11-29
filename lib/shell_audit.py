#!/usr/bin/env python3
"""Advisory shell-input audit. Never source inputs or display assigned values."""
from __future__ import annotations

import os
from pathlib import Path
import re
import shlex


SECRET_NAME = re.compile(r"KEY|TOKEN|SECRET|PASSWORD", re.I)
ASSIGNMENT = re.compile(r"^([A-Za-z_][A-Za-z_0-9]*)(?:\+)?=")
FUNCTION = re.compile(r"(?:^|[;\s])(?:function\s+[A-Za-z_][\w-]*|[A-Za-z_][\w-]*\s*\(\s*\))")
ALIAS = re.compile(r"(?:^|[;\s])alias\s")
PRINT = re.compile(r"(?:^|[;|&()\s])(?:echo|printf|print|cat|tee)\s")
OWNER = re.compile(r"^\s*#\s*owner:\s*(\S.*?)\s*$")


def outcome(subject: str, message: str, kind: str = "advisory") -> None:
    fields = (kind, "Shell inputs", subject, message)
    print("\t".join(re.sub(r"[\t\r\n]", " ", field) for field in fields))


def inputs(home: Path):
    yield home / ".shell.env", "environment", "user"
    yield home / ".shell.local", "interactive", "user"
    for directory, layer in ((".shell.env.d", "environment"), (".shell.local.d", "interactive")):
        root = home / directory
        if root.exists() or root.is_symlink():
            yield root, layer, "tools"
        for path in sorted(root.glob("*.sh")):
            yield path, layer, "unspecified"


def source_names(text: str, home: Path) -> set[Path]:
    """Recognize literal by-name sources; do not evaluate substitutions."""
    names = set()
    for line in text.splitlines():
        try:
            tokens = shlex.split(line, comments=True)
        except ValueError:
            continue
        for index, token in enumerate(tokens[:-1]):
            if token not in ("source", "."):
                continue
            name = tokens[index + 1].rstrip(";")
            name = name.replace("${HOME}", str(home)).replace("$HOME", str(home))
            if name.startswith("~/"):
                name = str(home / name[2:])
            if "$" not in name and "`" not in name and "*" not in name:
                names.add(Path(name))
    return names


def in_checkout(path: Path) -> bool:
    try:
        target = path.resolve()
        return any((parent / ".git").exists() for parent in (target.parent, *target.parents))
    except (OSError, RuntimeError):
        return False


def assignment_names(text: str) -> set[str]:
    """Read literal assignment prefixes, never identifiers inside word values.

    Keep quotes and substitutions inside their enclosing word. This deliberately
    omits computed/quoted names; it does not evaluate shell syntax or expansions.
    """
    words, word, stack, documents = [], [], [], []
    index = 0
    while index < len(text):
        char = text[index]
        # A comment in a substitution/list cannot close its enclosing value.
        boundary = not word
        if stack and stack[-1] == ")" and index and (text[index - 1].isspace() or text[index - 1] in ";&|()"):
            cursor = index - 2
            while cursor >= 0 and text[cursor] == "\\":
                cursor -= 1
            boundary = (index - 2 - cursor) % 2 == 0
        if char == "#" and (not stack or stack[-1] == ")") and boundary:
            end = text.find("\n", index)
            index = len(text) if end < 0 else end
            continue
        if char == "\\" and (not stack or stack[-1] != "'"):
            if text[index:index + 2] == "\\\n":
                index += 2
                continue
            word.extend(text[index:index + 2])
            index += 2
            continue
        if stack and stack[-1] in ("'", "`"):
            word.append(char)
            if char == stack[-1]:
                stack.pop()
        elif char in ("'", '"', "`"):
            word.append(char)
            if stack and char == stack[-1]:
                stack.pop()
            elif not stack or stack[-1] != '"' or char == "`":
                stack.append(char)
        elif text[index:index + 2] in ("$(", "${", "<(", ">("):
            word.extend(text[index:index + 2])
            stack.append("}" if text[index + 1] == "{" else "arithmetic)" if text[index:index + 3] == "$((" else ")")
            index += 2
            continue
        elif text[index:index + 3] == "<<<" and (not stack or stack[-1] == ")"):
            word.extend("<<<")
            index += 3
            continue
        elif text[index:index + 2] == "<<" and (not stack or stack[-1] == ")"):
            strip_tabs = text[index:index + 3] == "<<-"
            cursor = index + (3 if strip_tabs else 2)
            while cursor < len(text) and text[cursor] in " \t":
                cursor += 1
            start, quote = cursor, ""
            while cursor < len(text):
                token = text[cursor]
                if token == "\\" and quote != "'":
                    cursor += 2
                    continue
                if quote:
                    if token == quote:
                        quote = ""
                elif token in ("'", '"'):
                    quote = token
                elif token.isspace() or token in ";&|()<>":
                    break
                cursor += 1
            delimiter, = shlex.split(text[start:cursor])
            documents.append((delimiter, strip_tabs))
            word.extend(text[index:cursor])
            index = cursor
            continue
        elif char == "\n" and documents and (not stack or stack[-1] not in ("'", '"', "`")):
            cursor = index + 1
            for delimiter, strip_tabs in documents:
                while cursor < len(text):
                    end = text.find("\n", cursor)
                    end = len(text) if end < 0 else end
                    data = text[cursor:end]
                    cursor = end + 1
                    if (data.lstrip("\t") if strip_tabs else data) == delimiter:
                        break
                else:
                    raise ValueError("incomplete here-document")
            documents.clear()
            if stack:
                word.append("\n")
            else:
                if word:
                    words.append("".join(word))
                    word = []
                words.append(";")
            index = cursor
            continue
        elif stack:
            word.append(char)
            if char == stack[-1][-1]:
                stack.pop()
            elif stack[-1].endswith(")") and char == "(":
                stack.append(stack[-1])
        elif char == "(" and word and word[-1] == "=":
            word.append(char)
            stack.append(")")
        elif char.isspace() or char in ";&|()":
            if word:
                words.append("".join(word))
                word = []
            if char == "\n" or char in ";&|()":
                words.append(";")
        else:
            word.append(char)
        index += 1
    if stack or documents:
        raise ValueError("incomplete syntax")
    if word:
        words.append("".join(word))
    names = set()
    command_position = True
    declaration = False
    for word in words:
        if word == ";":
            command_position, declaration = True, False
        elif command_position and word in ("if", "then", "else", "elif", "do", "while", "until", "!", "{", "}"):
            continue
        elif command_position and word in ("export", "declare", "typeset", "local", "readonly"):
            command_position, declaration = False, True
        elif command_position or declaration:
            match = ASSIGNMENT.match(word)
            if match:
                names.add(match[1])
            elif not declaration:
                command_position = False
    return names


def audit_input(path: Path, layer: str, default_owner: str, double_sources: set[Path], reported: set[str]) -> None:
    if not path.exists() and not path.is_symlink():
        return
    readable = path.is_file() and os.access(path, os.R_OK)
    text = ""
    if readable:
        try:
            text = path.read_text(errors="replace")
        except OSError:
            readable = False
    owner = next((match[1] for line in text.splitlines() if (match := OWNER.match(line))), default_owner)
    if path.is_dir():
        state = "fragment directory"
    elif readable:
        state = f"loaded by {layer} startup"
    else:
        state = "not loaded (not a readable regular file)"
    outcome(str(path), f"{layer}; owner: {owner}; {state}", "ok")
    if path.is_symlink() and in_checkout(path):
        outcome(str(path), f"owner: {owner}; symlink into a Git checkout; install a copy")
    if layer != "environment" or not readable:
        return
    # Conservative text checks describe possible violations. No code runs,
    # including unknown commands, redirections or command substitutions.
    code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
    if path.parent.name == ".shell.env.d":
        for regex, message in ((FUNCTION, "defines functions"), (ALIAS, "defines aliases"), (PRINT, "may print")):
            if regex.search(code):
                outcome(str(path), f"owner: {owner}; {message}; environment fragments must only set exports and PATH")
        if path in double_sources:
            outcome(str(path), f"owner: {owner}; also sourced by ~/.shell.env (double load)")
    try:
        names = assignment_names(text)
    except ValueError:
        outcome(str(path), f"could not parse {path}; findings may be incomplete")
        names = set()
    for name in sorted(names):
        if SECRET_NAME.search(name):
            reported.add(name)
            outcome(name, f"secret-looking environment name; owner: {owner}; input: {path}; value withheld")


def audit_inputs(home: Path) -> None:
    try:
        double_sources = source_names((home / ".shell.env").read_text(errors="replace"), home)
    except (OSError, RuntimeError):
        double_sources = set()
    reported = set()
    for path, layer, default_owner in inputs(home):
        try:
            audit_input(path, layer, default_owner, double_sources, reported)
        except (OSError, RuntimeError):
            outcome(str(path), "input could not be read or resolved; audit continues")
    # Inputs can source other files, so also report names in the caller's
    # inherited environment. Attribution cannot be inferred without execution.
    for name in sorted(os.environ.keys() - reported):
        if SECRET_NAME.search(name):
            outcome(name, "secret-looking inherited environment name; owner: unknown; value withheld")


def audit_processes(fingerprint: str, minimum_age: float = 60, proc_root: Path = Path("/proc")) -> None:
    """Linux environ describes inherited state at exec, not later shell exports."""
    if not proc_root.is_dir():
        outcome("processes", "inherited environment audit unavailable (no /proc)")
        return
    if not fingerprint:
        outcome("processes", "current fingerprint unavailable; retry after inputs stop changing")
        return
    try:
        uptime = float((proc_root / "uptime").read_text().split()[0])
        ticks = os.sysconf("SC_CLK_TCK")
    except (OSError, ValueError):
        outcome("processes", "inherited environment audit unavailable (process clock unreadable)")
        return
    unreadable = 0
    for proc in sorted(proc_root.glob("[0-9]*")):
        try:
            if proc.stat().st_uid != os.getuid():
                continue
            stat = (proc / "stat").read_text().rsplit(") ", 1)[1].split()
            if uptime - int(stat[19]) / ticks < minimum_age:
                continue
            environment = dict(item.split(b"=", 1) for item in (proc / "environ").read_bytes().split(b"\0") if b"=" in item)
            inherited = environment.get(b"_DOTFILES_ENV_FINGERPRINT")
            # Only this HOME's process trees use the inputs being audited.
            if environment.get(b"HOME") != os.fsencode(Path.home()):
                continue
            legacy = b"_DOTFILES_ENV_LOADED" in environment
            if inherited is None and not legacy:
                continue
            if inherited == os.fsencode(fingerprint):
                continue
            name = (proc / "comm").read_text().strip()
        except (OSError, ValueError, IndexError):
            unreadable += 1
            continue
        if environment.get(b"DIRENV_DIFF") or environment.get(b"DIRENV_WATCHES"):
            message = "stale under active direnv; refreshes outside it; restart to refresh this process"
        else:
            message = "inherited environment is stale; restart to refresh this process; new shells will refresh automatically"
        outcome(f"pid {proc.name} ({name})", message)
    if unreadable:
        outcome("processes", f"{unreadable} process(es) exited or could not be read; audit is best effort")


if __name__ == "__main__":
    import sys
    fingerprint = sys.argv[1] if len(sys.argv) > 1 else ""
    audit_inputs(Path.home())
    if (os.environ.get("DIRENV_DIFF") or os.environ.get("DIRENV_WATCHES")) and os.environ.get("_DOTFILES_ENV_FINGERPRINT") != fingerprint:
        outcome("environment", "stale under active direnv; refreshes outside it")
    audit_processes(fingerprint)
