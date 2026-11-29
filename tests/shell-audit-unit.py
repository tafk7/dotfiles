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


if __name__ == "__main__":
    unittest.main()
