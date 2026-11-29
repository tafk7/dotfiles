#!/usr/bin/env python3
"""The advisory audit reports names without exposing assignment contents."""
import contextlib
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
import shell_audit


class InputAudit(unittest.TestCase):
    def report(self, text):
        with tempfile.TemporaryDirectory() as root:
            home = Path(root)
            (home / ".shell.env").write_text(text)
            stream = io.StringIO()
            with contextlib.redirect_stdout(stream), patch.dict(os.environ, {}, clear=True):
                shell_audit.audit_inputs(home)
            return stream.getvalue()

    def test_values_are_never_assignment_names(self):
        text = '''export SERVICE_TOKEN="Zm9vYmFy/abKeyQz9=="
export SERVICE_URL="https://example.test/?apikey=hidden&sessionToken=hidden"
printf '%s' 'ARGUMENT_SECRET=hidden'
export SAFE=$(printf '%s' 'NESTED_SECRET=hidden')
export OTHER=`printf '%s' BACKTICK_KEY=hidden`
export QUOTED='export QUOTED_SECRET=hidden; TOKEN_PART=value'
'''
        output = self.report(text)
        self.assertIn("SERVICE_TOKEN\t", output)
        for value in ("abKeyQz9", "apikey", "sessionToken", "ARGUMENT_SECRET",
                      "NESTED_SECRET", "BACKTICK_KEY", "QUOTED_SECRET", "TOKEN_PART"):
            self.assertNotIn(value, output)

    def test_command_position_assignments(self):
        output = self.report('''FIRST_KEY=one command arg; SECOND_TOKEN=two
true && export THIRD_SECRET=three FOURTH_PASSWORD=four
false || readonly FIFTH_KEY=five
declare -x SIXTH_TOKEN=six; typeset -gx SEVENTH_SECRET=seven
local EIGHTH_KEY=eight
''')
        for name in ("FIRST_KEY", "SECOND_TOKEN", "THIRD_SECRET", "FOURTH_PASSWORD",
                     "FIFTH_KEY", "SIXTH_TOKEN", "SEVENTH_SECRET", "EIGHTH_KEY"):
            self.assertIn(name + "\t", output)

    def test_here_document_data_is_not_an_assignment(self):
        output = self.report("cat <<'DATA'\nVALUE_SECRET=hidden\nDATA\nexport ACTUAL_KEY=hidden\n")
        self.assertNotIn("VALUE_SECRET", output)
        self.assertIn("ACTUAL_KEY\t", output)

    def test_array_values_are_never_names(self):
        values = ("dGhpc0tleQabcKEY", "ARRAY_SECRET", "APPEND_TOKEN", "INDEX_SECRET")
        output = self.report('''TOKENS=(dGhpc0tleQabcKEY== 'ARRAY_SECRET=hidden')
TOKENS+=(APPEND_TOKEN=hidden)
SAFE[1]=(INDEX_SECRET=hidden)
export ACTUAL_KEY=hidden
''')
        self.assertIn("ACTUAL_KEY\t", output)
        for value in values:
            self.assertNotIn(value, output)
        for line in output.splitlines():
            fields = line.split("\t")
            if "secret-looking" in fields[-1]:
                self.assertRegex(fields[2], r"^[A-Za-z_][A-Za-z0-9_]*$")

    def test_substitution_here_document_values_are_never_names(self):
        output = self.report('''SAFE=$(cat <<DATA
a)
abKeyQz9=hidden
DATA
)
export ACTUAL_KEY=hidden
''')
        self.assertNotIn("abKeyQz9", output)
        self.assertIn("ACTUAL_KEY\t", output)

    def test_here_string_does_not_hide_following_names(self):
        output = self.report('read -r X <<< "$Y"\nexport ACTUAL_KEY=hidden\n')
        self.assertIn("ACTUAL_KEY\t", output)
        self.assertNotIn("could not parse", output)

    def test_substitution_here_document_apostrophe_is_data(self):
        output = self.report("SAFE=$(cat <<DATA\nit's data\nDATA\n)\nexport ACTUAL_KEY=hidden\n")
        self.assertIn("ACTUAL_KEY\t", output)
        self.assertNotIn("could not parse", output)

    def test_substitution_comment_does_not_close_its_value(self):
        output = self.report("SAFE=$(printf data # )\nVALUE_SECRET=hidden\n)\nexport ACTUAL_KEY=hidden\n")
        self.assertNotIn("VALUE_SECRET", output)
        self.assertIn("ACTUAL_KEY\t", output)

    def test_assignment_continuation(self):
        output = self.report("A_KEY=one \\\nB_TOKEN=two command\n")
        self.assertIn("A_KEY\t", output)
        self.assertIn("B_TOKEN\t", output)

    def test_incomplete_syntax_has_one_parse_advisory(self):
        for text in ("export SAFE='unfinished", "cat <<DATA\nunclosed\n"):
            with self.subTest(text=text):
                output = self.report(text)
                self.assertEqual(output.count("could not parse"), 1)
                self.assertIn("findings may be incomplete", output)
                self.assertNotIn("unfinished", output)

    def test_symlink_loop_does_not_stop_audit(self):
        with tempfile.TemporaryDirectory() as root:
            home = Path(root)
            directory = home / ".shell.env.d"
            directory.mkdir()
            (directory / "00-loop.sh").symlink_to("00-loop.sh")
            (directory / "10-after.sh").write_text("export AFTER_KEY=hidden\n")
            stream = io.StringIO()
            with contextlib.redirect_stdout(stream), patch.dict(os.environ, {}, clear=True):
                # Python releases differ in resolve()'s loop exception.
                with patch.object(Path, "resolve", side_effect=RuntimeError("Symlink loop")):
                    shell_audit.audit_inputs(home)
            self.assertIn("00-loop.sh", stream.getvalue())
            self.assertIn("AFTER_KEY\t", stream.getvalue())

    def test_fragment_directory_link_to_checkout_root_is_flagged(self):
        with tempfile.TemporaryDirectory() as root:
            home = Path(root) / "home"
            checkout = Path(root) / "checkout"
            home.mkdir()
            (checkout / ".git").mkdir(parents=True)
            (checkout / "10-input.sh").write_text("export EXAMPLE_SETTING=value\n")
            (home / ".shell.env.d").symlink_to(checkout)
            stream = io.StringIO()
            original_exists = Path.exists

            def exists(path):
                # Keep unrelated checkouts above the temporary root out of this test.
                return path == checkout / ".git" if path.name == ".git" else original_exists(path)

            with contextlib.redirect_stdout(stream), patch.dict(os.environ, {}, clear=True), patch.object(Path, "exists", exists):
                shell_audit.audit_inputs(home)
            self.assertIn("symlink into a Git checkout", stream.getvalue())

    def test_denied_process_reads_have_one_summary(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "uptime").write_text("1000 1000\n")
            for pid in range(1, 148):
                proc = root / str(pid)
                proc.mkdir()
                (proc / "stat").write_text(f"{pid} (worker) " + " ".join(["S"] + ["0"] * 19))
            stream = io.StringIO()
            with contextlib.redirect_stdout(stream), patch.object(Path, "read_bytes", side_effect=PermissionError):
                shell_audit.audit_processes("current", minimum_age=0, proc_root=root)
            self.assertEqual(len(stream.getvalue().splitlines()), 1)
            self.assertIn("147 process(es)", stream.getvalue())


if __name__ == "__main__":
    unittest.main()
