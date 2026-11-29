#!/usr/bin/env python3
"""Freshness at cache/mtime/option boundaries in both supported shells."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Freshness(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.home = self.root / "home"
        self.cache = self.root / "cache"
        self.home.mkdir()
        self.cache.mkdir()
        self.env = dict(os.environ, HOME=str(self.home), XDG_CACHE_HOME=str(self.cache),
                        DOTFILES_DIR=str(ROOT), PATH="/usr/local/bin:/usr/bin:/bin")
        for name in list(self.env):
            if name.startswith("_DOTFILES_") or name in ("DIRENV_DIFF", "DIRENV_WATCHES", "BASH_ENV", "ENV", "BASHOPTS", "SHELLOPTS"):
                self.env.pop(name)

    def tearDown(self):
        self.cache.chmod(0o755)
        self.temp.cleanup()

    def write(self, path, text, stamp=None):
        path.write_text(text)
        stamp = time.time_ns() - 10_000_000_000 if stamp is None else stamp
        os.utime(path, ns=(stamp, stamp))

    def shell(self, shell, env=None, before="", after=":"):
        if not shutil.which(shell):
            self.skipTest(shell + " unavailable")
        arguments = [shell, "--noprofile", "--norc"] if shell == "bash" else [shell, "-f"]
        result = subprocess.run(arguments + ["-c", (before or ":") + '; source "$DOTFILES_DIR/shell/env.sh"; ' + after + '; command env -0'],
                                env=env or self.env, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertEqual(result.stderr, b"")
        return dict(item.decode().split("=", 1) for item in result.stdout.split(b"\0") if item)

    def test_readonly_cache_nested_matching_inputs(self):
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                self.write(self.home / ".shell.env", 'export MY_LIBPATH="$HOME/lib${MY_LIBPATH:+:$MY_LIBPATH}"\n')
                self.cache.chmod(0o555)
                env = self.env
                for _ in range(6):
                    env = self.shell(shell, env)
                self.assertEqual(env["MY_LIBPATH"], str(self.home / "lib"))

    def test_warm_zsh_cache_under_posix_strings(self):
        self.write(self.home / ".shell.env", "export LOAD_COUNT=$(( ${LOAD_COUNT:-0} + 1 ))\n")
        parent = self.shell("zsh")
        for options in ("emulate sh", "emulate ksh", "setopt posix_strings",
                        "emulate sh; setopt no_unset"):
            with self.subTest(options=options):
                before = options + '; source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 1 ]] || exit 82; [[ -o posix_strings ]] || exit 83'
                child = self.shell("zsh", parent, before=before,
                                   after='[[ -o posix_strings ]] || exit 84')
                self.assertEqual(child["LOAD_COUNT"], "1")
                self.assertEqual(child["_DOTFILES_ENV_FINGERPRINT"], parent["_DOTFILES_ENV_FINGERPRINT"])

    def test_index_prefix_is_literal_byte_data(self):
        home = self.root / ("home-\u00e5-[*?]" + "-long" * 20)
        home.mkdir()
        fragments = home / ".shell.env.d"
        fragments.mkdir()
        self.write(fragments / "10-\u03bb-[*?]|line\n.sh", "export LITERAL_VALUE=correct\n")
        expected = None
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                env = self.env | {"HOME": str(home), "LC_ALL": "C.UTF-8"}
                parent = self.shell(shell, env)
                child = self.shell(shell, parent, before='source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 1 ]] || exit 80')
                self.assertEqual(child["LITERAL_VALUE"], "correct")
                self.assertEqual(parent["_DOTFILES_ENV_FINGERPRINT"], child["_DOTFILES_ENV_FINGERPRINT"])
                if expected is not None:
                    self.assertEqual(child["_DOTFILES_ENV_FINGERPRINT"], expected)
                expected = child["_DOTFILES_ENV_FINGERPRINT"]
                # Damaging a byte in the framing prefix must cause a miss even
                # when the remaining references are valid.
                index = self.cache / "dotfiles/env-v4/current"
                data = index.read_bytes()
                index.write_bytes(data.replace(b"v4|", b"v4?", 1))
                result = subprocess.run(
                    [shell, "-c", 'source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 0 ]]'],
                    env=parent, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                self.assertEqual(result.stderr, b"")
                self.shell(shell, env)

    def test_path_membership_preserves_literal_keys(self):
        marker = self.root / "must-not-run"
        entries = ["/usr/bin", "/bin", "@", "*", str(self.root / "space [*?]"),
                   str(self.root / "quote'\"\\"), f"$(/usr/bin/touch {marker})", str(self.root / "\u03bb")]
        expected = ":".join(entries)
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                arguments = [shell, "--noprofile", "--norc", "-c"] if shell == "bash" else [shell, "-dfc"]
                body = '''set -u
source "$DOTFILES_DIR/shell/env-path.sh"
_dotfiles_env_previous_path=""
_dotfiles_env_inherited_path="$PATH"
_dotfiles_env_finish_path
[[ "$PATH" == "$EXPECTED" && "$_DOTFILES_ENV_PATH" == "$EXPECTED" ]]
'''
                result = subprocess.run(arguments + [body], env=self.env | {"PATH": expected + ":*:@:", "EXPECTED": expected}, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                self.assertEqual(result.stderr, b"")
                self.assertFalse(marker.exists())

    def test_zsh_buffered_index_preserves_corruption_checks(self):
        self.write(self.home / ".shell.env", "export BUFFER_VALUE=correct\n")
        parent = self.shell("zsh")
        index = self.cache / "dotfiles/env-v4/current"
        original = index.read_bytes()
        self.assertFalse(original.endswith(b"\n"))
        for damage in (original + b"\0", original + b"\n", original[:-1], b"foreign" + original):
            with self.subTest(damage=damage[-8:]):
                index.write_bytes(damage)
                result = subprocess.run(
                    ["zsh", "-dfc", 'set -eu; source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 0 ]]'],
                    env=parent, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                self.assertEqual(result.stderr, b"")
                self.assertEqual(index.read_bytes(), damage)
        index.write_bytes(original)
        self.assertEqual(self.shell("zsh", parent)["BUFFER_VALUE"], "correct")

    def test_zsh_buffered_reader_falls_back_without_overwriting_caller(self):
        self.write(self.home / ".shell.env", "export BUFFER_VALUE=correct\n")
        parent = self.shell("zsh")
        for before, after in (
            ('typeset -A mapfile=(sentinel preserved); set -eu', '[[ "${mapfile[sentinel]}" == preserved ]] || exit 80'),
            ('typeset mapfile=preserved; set -eu', '[[ "$mapfile" == preserved ]] || exit 80'),
            ('zmodload() { return 1; }; set -eu', '[[ "$BUFFER_VALUE" == correct ]] || exit 81'),
        ):
            with self.subTest(before=before):
                child = self.shell("zsh", parent, before=before, after=after)
                self.assertEqual(child["_DOTFILES_ENV_FINGERPRINT"], parent["_DOTFILES_ENV_FINGERPRINT"])

    def test_missing_capture_helper_never_freezes_children(self):
        repo = self.root / "partial-copy"
        (repo / "shell").mkdir(parents=True)
        for name in ("env.sh", "env-fingerprint.sh", "env-path.sh"):
            shutil.copy2(ROOT / "shell" / name, repo / "shell" / name)
        self.env["DOTFILES_DIR"] = str(repo)
        path = self.home / ".shell.env"
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                self.write(path, "export CAPTURE_VALUE=one\n")
                arguments = [shell, "--noprofile", "--norc"] if shell == "bash" else [shell, "-f"]

                def load(env):
                    result = subprocess.run(arguments + ["-c", 'source "$DOTFILES_DIR/shell/env.sh"; command env -0'],
                                            env=env, capture_output=True)
                    self.assertEqual(result.returncode, 0, result.stderr.decode())
                    # A partial install reports its missing helper on stderr.
                    return dict(item.decode().split("=", 1) for item in result.stdout.split(b"\0") if item)

                parent = load(self.env)
                self.write(path, "export CAPTURE_VALUE=two\n")
                child = load(parent)
                self.assertEqual(child["CAPTURE_VALUE"], "two")
                self.assertEqual(parent["_DOTFILES_ENV_FINGERPRINT"], "")
                self.assertEqual(child["_DOTFILES_ENV_FINGERPRINT"], "")

    def test_readonly_missing_cache_ancestor_never_starts_writer(self):
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        log = self.root / "mkdir-calls"
        stub = bin_dir / "mkdir"
        stub.write_text('#!/bin/sh\nprintf "mkdir\\n" >> "$CACHE_WRITE_LOG"\nexec /bin/mkdir "$@"\n')
        stub.chmod(0o755)
        self.write(self.home / ".shell.env", 'export MY_LIBPATH="$HOME/lib${MY_LIBPATH:+:$MY_LIBPATH}"\n')
        for shell in ("bash", "zsh"):
            for location in ("home", "xdg"):
                with self.subTest(shell=shell, location=location):
                    env = dict(self.env, PATH=str(bin_dir) + ":/usr/bin:/bin", CACHE_WRITE_LOG=str(log))
                    if location == "home":
                        env.pop("XDG_CACHE_HOME")
                        self.home.chmod(0o555)
                    else:
                        env["XDG_CACHE_HOME"] = str(self.cache / "absent" / "nested")
                        self.cache.chmod(0o555)
                    try:
                        log.write_text("")
                        for _ in range(3):
                            env = self.shell(shell, env)
                        self.assertEqual(env["MY_LIBPATH"], str(self.home / "lib"))
                        self.assertEqual(log.read_text(), "")
                    finally:
                        self.home.chmod(0o755)
                        self.cache.chmod(0o755)

    def test_unset_epochseconds_under_nounset_keeps_recent_input_racy(self):
        cases = (
            ("fallback", "unset EPOCHSECONDS; set -u", time.time_ns()),
            ("unavailable", 'unset EPOCHSECONDS; set -u; printf() { [[ "$1" != -v ]] || return 1; builtin printf "$@"; }', time.time_ns() - 10_000_000_000),
        )
        for label, before, stamp in cases:
            with self.subTest(clock=label):
                self.write(self.home / ".shell.env", "export CLOCK_VALUE=partial\n", stamp)
                parent = self.shell("bash", before=before)
                self.assertTrue(parent["_DOTFILES_ENV_FINGERPRINT"].endswith("racy|"))
                self.assertFalse((self.cache / "dotfiles/env-v4/current").exists())

    def test_recent_same_mtime_save_is_not_cached(self):
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                stamp = time.time_ns()
                path = self.home / ".shell.env"
                self.write(path, "export SAVE_VALUE=partial\n", stamp)
                parent = self.shell(shell)
                self.write(path, "export SAVE_VALUE=complete\n", stamp)
                self.assertEqual(self.shell(shell, parent)["SAVE_VALUE"], "complete")
                # Once the racy input ages, an old partial parent still refreshes.
                time.sleep(2.1)
                self.assertEqual(self.shell(shell, parent)["SAVE_VALUE"], "complete")

    def test_same_mtime_symlink_file_and_directory_retargets(self):
        for shell in ("bash", "zsh"):
            for directory in (False, True):
                with self.subTest(shell=shell, directory=directory):
                    stamp = time.time_ns() - 10_000_000_000
                    a, b = self.root / "a", self.root / "b"
                    if directory:
                        a.mkdir(exist_ok=True); b.mkdir(exist_ok=True)
                        self.write(a / "10-input.sh", "export SWITCH_VALUE=a\n", stamp)
                        self.write(b / "10-input.sh", "export SWITCH_VALUE=b\n", stamp)
                        link = self.home / ".shell.env.d"
                    else:
                        self.write(a, "export SWITCH_VALUE=a\n", stamp)
                        self.write(b, "export SWITCH_VALUE=b\n", stamp)
                        link = self.home / ".shell.env"
                    link.symlink_to(a)
                    try:
                        parent = self.shell(shell)
                        link.unlink(); link.symlink_to(b)
                        self.assertEqual(self.shell(shell, parent)["SWITCH_VALUE"], "b")
                    finally:
                        link.unlink()
                        if directory:
                            shutil.rmtree(a); shutil.rmtree(b)
                        else:
                            a.unlink(); b.unlink()

    def test_shell_options_and_harness_prepend(self):
        cases = [("bash", "shopt -s failglob; export BASHOPTS"), ("bash", "shopt -s nullglob; export BASHOPTS"),
                 ("zsh", "setopt ksh_arrays"), ("zsh", "emulate sh"),
                 ("zsh", "emulate ksh"), ("zsh", "setopt warn_create_global")]
        for shell, options in cases:
            with self.subTest(shell=shell, options=options):
                self.write(self.home / ".shell.env", "export OPTION_VALUE=one\n")
                if shell == "bash":
                    check = 'shopt -q ' + ("failglob" if "failglob" in options else "nullglob") + ' || exit 81'
                else:
                    check = '[[ -o ' + ("warn_create_global" if "warn_create_global" in options else "ksh_arrays") + ' ]] || exit 81'
                parent = self.shell(shell, before=options, after=check)
                parent["PATH"] = str(self.home / "harness") + ":" + parent["PATH"]
                self.write(self.home / ".shell.env", "export OPTION_VALUE=two\n", time.time_ns() - 20_000_000_000)
                child = self.shell(shell, parent, options, check)
                self.assertEqual(child["OPTION_VALUE"], "two")
                self.assertTrue(child["PATH"].startswith(str(self.home / "harness") + ":"))
                self.assertEqual(self.shell(shell, child, options, check)["PATH"], child["PATH"])

    def test_plain_inputs_do_not_reuse_linked_references(self):
        stamp = time.time_ns() - 10_000_000_000
        self.write(self.home / ".shell.env", "export LOAD_COUNT=$(( ${LOAD_COUNT:-0} + 1 ))\n", stamp)
        directory = self.home / ".shell.env.d"
        directory.mkdir()
        self.write(directory / "10-plain.sh", "export PLAIN_VALUE=plain\n", stamp)
        target = self.root / "linked.sh"
        self.write(target, "export LINKED_VALUE=linked\n", stamp)
        (directory / "20-linked.sh").symlink_to(target)
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                parent = self.shell(shell)
                for child_shell in ("bash", "zsh"):
                    child = self.shell(child_shell, parent, before='source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 1 ]] || exit 82')
                    self.assertEqual(child["LOAD_COUNT"], "1")
                    self.assertEqual(child["_DOTFILES_ENV_FINGERPRINT"], parent["_DOTFILES_ENV_FINGERPRINT"])

    def test_symlink_target_with_trailing_newline_warms_cache(self):
        stamp = time.time_ns() - 10_000_000_000
        a, b = self.root / "target-a\n", self.root / "target-b\n"
        self.write(a, "export TARGET_VALUE=a\n", stamp)
        self.write(b, "export TARGET_VALUE=b\n", stamp)
        link = self.home / ".shell.env"
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                link.symlink_to(a)
                try:
                    parent = self.shell(shell)
                    self.shell(shell, parent, before='source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 1 ]] || exit 82')
                    link.unlink(); link.symlink_to(b)
                    self.assertEqual(self.shell(shell, parent)["TARGET_VALUE"], "b")
                finally:
                    link.unlink()


if __name__ == "__main__":
    unittest.main()
