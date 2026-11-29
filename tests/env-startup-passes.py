#!/usr/bin/env python3
"""Count real startup checks without changing the benchmark or its gate."""
import importlib.util
import os
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("benchmark", ROOT / "tests/startup-benchmark.py")
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class StartupPasses(unittest.TestCase):
    def setUp(self):
        self.fixture = benchmark.Fixture(ROOT)
        self.addCleanup(self.fixture.close)
        self.log = self.fixture.root / "passes"
        helper = self.fixture.tree / "shell/env-fingerprint.sh"
        stamp = helper.stat()
        helper.write_text(helper.read_text().replace(
            "_dotfiles_env_fingerprint() {", '_dotfiles_env_fingerprint() {\n    printf "check\\n" >> "$DOTFILES_PASS_LOG"', 1))
        os.utime(helper, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        self.fixture.env["DOTFILES_PASS_LOG"] = str(self.log)
        for env in self.fixture.inherited.values():
            env["DOTFILES_PASS_LOG"] = str(self.log)

    def run_shell(self, shell, mode, body=":", env=None, count=1, login=False):
        self.log.write_text("")
        env = self.fixture.inherited[shell] if env is None else env
        argv = self.fixture.command(shell, mode, body + '; unset HISTFILE; printf "DONE\\n"')
        if login:
            argv[1] = "-lic" if shell == "bash" else "-dlic"
        _, output = benchmark.execute(argv, env, self.fixture.tree, mode == "interactive")
        self.assertEqual(output.strip(), b"DONE")
        self.assertEqual(self.log.read_text().splitlines(), ["check"] * count, (shell, mode))

    def test_one_check_in_each_startup_and_child(self):
        for shell in ("bash", "zsh"):
            for mode in ("inherited", "interactive"):
                with self.subTest(shell=shell, mode=mode):
                    self.run_shell(shell, mode)
                    self.run_shell(shell, mode, env=self.fixture.env)
                    child = 'bash -lc :' if shell == "bash" else 'zsh -dc :'
                    self.run_shell(shell, mode, child, count=2)

    def test_interactive_marker_is_consumed_and_not_exported(self):
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                self.run_shell(shell, "interactive", '[[ -z "${_dotfiles_env_startup_checked+x}" ]] || exit 90')

    def test_allexport_handoff_cannot_skip_direct_init_in_child(self):
        home = self.fixture.root / "home"
        path = home / ".shell.env"
        path.write_text("set -a\nexport HANDOFF_VALUE=ready\n")
        os.utime(path, (1_000_000_000, 1_000_000_000))
        # Let the profile run interactively without the usual init handoff.
        (home / ".bash_profile").unlink()
        (home / ".zshrc").unlink()
        children = {
            "bash": "bash --noprofile --norc -ic 'SHELL_NAME=bash; source \"$DOTFILES_DIR/shell/init.sh\"; unset HISTFILE'",
            "zsh": "zsh -dfic 'SHELL_NAME=zsh; source \"$DOTFILES_DIR/shell/init.sh\"; unset HISTFILE'",
        }
        for shell, child in children.items():
            cases = (
                ("child", child, 2),
                # A foreign/legacy export must not defeat the PID guard either.
                ("inherited", "export _dotfiles_env_startup_checked; " + child, 2),
                ("state", '[[ -o allexport ]] || exit 96; if command env | /usr/bin/grep -q "^_dotfiles_env_startup_checked="; then exit 97; fi; [[ "$_dotfiles_env_startup_checked" == "$$" ]] || exit 98', 1),
            )
            for case, body, count in cases:
                with self.subTest(shell=shell, case=case):
                    self.run_shell(shell, "interactive", body, env=self.fixture.env,
                                   count=count, login=shell == "bash")

    def test_interactive_login_and_interactive_child_check_once(self):
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                self.run_shell(shell, "interactive", login=True)
                child = "bash -ic 'unset HISTFILE'" if shell == "bash" else "zsh -dic 'unset HISTFILE'"
                self.run_shell(shell, "interactive", child, count=2)

    def test_explicit_bash_env_still_checks_once(self):
        self.log.write_text("")
        # The benchmark's tool stubs are Bash scripts. Under BASH_ENV they
        # would recursively start themselves through direnv activation.
        env = self.fixture.env | {"BASH_ENV": str(self.fixture.root / "home/.bashrc"), "PATH": "/usr/bin:/bin"}
        benchmark.execute(["/bin/bash", "-c", ":"], env, self.fixture.tree)
        self.assertEqual(self.log.read_text().splitlines(), ["check"])

    def test_soft_reload_and_direct_init_still_check(self):
        for shell in ("bash", "zsh"):
            for action in ('reload --soft', 'source "$DOTFILES_DIR/shell/init.sh"'):
                with self.subTest(shell=shell, action=action):
                    self.run_shell(shell, "interactive", action, count=2)

    def test_stale_input_reaches_interactive_child(self):
        path = self.fixture.root / "home/.shell.env"
        for shell in ("bash", "zsh"):
            with self.subTest(shell=shell):
                path.write_text("export STARTUP_VALUE=one\n")
                os.utime(path, (1_000_000_000, 1_000_000_000))
                _, raw = benchmark.execute(self.fixture.command(shell, "first-env", "command env -0"),
                                           self.fixture.env, self.fixture.tree)
                parent = dict(item.decode().split("=", 1) for item in raw.split(b"\0") if item)
                path.write_text("export STARTUP_VALUE=two\n")
                os.utime(path, (1_000_000_001, 1_000_000_001))
                self.run_shell(shell, "interactive", '[[ "$STARTUP_VALUE" == two ]] || exit 91', env=parent)

    def test_zsh_index_reader_preserves_module_and_parameter_state(self):
        entry = self.fixture.tree / "entry/zshenv"
        original, stamp = entry.read_text(), entry.stat()
        setups = (
            ("", False, '[[ "${+mapfile}" == 0 ]] || exit 92'),
            ("zmodload zsh/mapfile\n", True, '[[ "${+mapfile}" == 1 && "${(t)mapfile}" == association*special* ]] || exit 93'),
            ("zmodload -F zsh/mapfile -p:mapfile\n", True, '[[ "${+mapfile}" == 0 ]] || exit 93'),
            ("typeset mapfile=preserved\n", False, '[[ "${+mapfile}" == 1 && "$mapfile" == preserved ]] || exit 94'),
        )
        for setup, preloaded, assertion in setups:
            entry.write_text(setup + original)
            os.utime(entry, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
            for damage in ("matching", "missing", "corrupt"):
                with self.subTest(preloaded=preloaded, damage=damage, setup=setup):
                    index = self.fixture.root / "cache/dotfiles/env-v4/current"
                    if damage == "missing":
                        index.unlink(missing_ok=True)
                    elif damage == "corrupt":
                        index.write_bytes(index.read_bytes() + b"\0")
                    modules = '[[ "$(zmodload -L)" == *zsh/mapfile* ]]' if preloaded else '[[ "$(zmodload -L)" != *zsh/mapfile* ]]'
                    self.run_shell("zsh", "interactive", assertion + '; ' + modules + ' || exit 95')


if __name__ == "__main__":
    unittest.main()
