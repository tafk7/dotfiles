"""Exercise the public commands with a fake laptop answering staging requests."""
import base64
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(sys.argv.pop(1)).resolve()
WINDOWS = [r"C:\Users\you\My files", "C:/Users/you/My files",
           r"\\server\share\My files", "/C:/Users/you/My files",
           "file:///C:/Users/you/My%20files"]


def values(output, name):
    return [base64.b64decode(v).decode() for v in re.findall(
        rb"SetUserVar=" + name.encode() + rb"=([A-Za-z0-9+/=]+)", output)]


class Transfers(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.work = Path(self.tmp.name)
        self.home = self.work / "home"
        self.home.mkdir()
        self.env = dict(os.environ, HOME=str(self.home), TERM_PROGRAM="WezTerm",
                        UP_TIMEOUT="1", DL_PATH="")
        self.env.pop("TMUX", None)
        self.env.pop("LC_TAFK_WEZTERM", None)
        for name in ["a", "b", "--to"]:
            (self.work / name).write_text(name)

    def run_dl(self, *args):
        return subprocess.run(["setsid", "-w", ROOT / "bin/dl", *args],
                              cwd=self.work, env=self.env, capture_output=True, timeout=4)

    def upload(self, *args, answer="ok", laptop=True):
        env = dict(self.env)
        if not laptop:
            env.pop("TERM_PROGRAM", None)
        elif laptop == "ssh":
            env.pop("TERM_PROGRAM", None)
            env.setdefault("LC_TAFK_WEZTERM", "123456abcdef")
        with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
            process = subprocess.Popen(["setsid", "-w", ROOT / "bin/up", *args],
                                       cwd=self.work, env=env, stdout=out, stderr=err)
            deadline = time.monotonic() + 4
            requests = []
            try:
                while process.poll() is None and time.monotonic() < deadline:
                    output = os.pread(out.fileno(), 100000, 0)
                    for value in values(output, "up_request"):
                        if value in requests:
                            continue
                        requests.append(value)
                        slot = self.home / ".cache/up" / value.split("\n")[0]
                        if answer == "ok":
                            (slot / "report.txt").write_text(str(len(requests)))
                        (slot / ".status").write_text(answer)
                    time.sleep(.02)
                process.wait(timeout=1)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
            return process.returncode, requests, os.pread(err.fileno(), 100000, 0).decode()

    def test_download_destination_shapes(self):
        for path in WINDOWS:
            with self.subTest(path=path):
                result = self.run_dl("a", "b", path)
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                requests = values(result.stdout, "dl_fetch")
                self.assertEqual(len(requests), 1)
                rows = requests[0].split("\n")
                self.assertEqual(rows[:2], ["batch", path])
                self.assertEqual([v.split("/")[1] for v in rows[2:]], ["a", "b"])

    def test_download_host_names_are_all_sources(self):
        for last in ["b", "./b", str(self.work / "b"), "C:relative", "~literal"]:
            with self.subTest(last=last):
                if last in ["C:relative", "~literal"]:
                    (self.work / last).write_text(last)
                result = self.run_dl("a", last)
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                self.assertEqual(len(values(result.stdout, "dl_fetch")), 1)
                self.assertEqual(len(values(result.stdout, "dl_fetch")[0].split("\n")), 4)

    def test_destination_without_download_source(self):
        for path in WINDOWS:
            with self.subTest(path=path):
                result = self.run_dl(path)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("at least one host file", result.stderr.decode())

    def test_upload_all_windows_shapes_are_sources(self):
        for path in WINDOWS:
            with self.subTest(path=path):
                rc, requests, error = self.upload(path, "D:/other.txt")
                self.assertEqual(rc, 0, error)
                self.assertEqual([v.split("\n")[1] for v in requests], [path, "D:/other.txt"])
                self.assertEqual((self.work / "report.txt").read_text(), "1")
                self.assertTrue((self.work / "report (1).txt").exists())
                self.assertEqual((self.work / "report.txt").stat().st_mode,
                                 (self.work / "report (1).txt").stat().st_mode)
                for file in self.work.glob("report*"):
                    file.unlink()

    def test_host_destinations_and_multiple_uploads(self):
        for dest in ["sub", "sub/", "./sub", str(self.work / "sub"), str(self.home), "~"]:
            with self.subTest(dest=dest):
                (self.work / "sub").mkdir(exist_ok=True)
                # A quoted ~ is an ordinary host name; unquoted ~ is expanded by bash.
                (self.work / "~").mkdir(exist_ok=True)
                rc, requests, error = self.upload("C:/a.txt", "D:/b.txt", dest)
                self.assertEqual(rc, 0, error)
                self.assertEqual([v.split("\n")[1] for v in requests], ["C:/a.txt", "D:/b.txt"])
                self.assertTrue(all(v.split("\n")[2].endswith("/") for v in requests))

    def test_one_upload_can_be_renamed(self):
        rc, requests, error = self.upload("C:/a.txt", "renamed.txt")
        self.assertEqual(rc, 0, error)
        self.assertEqual(len(requests), 1)
        self.assertEqual((self.work / "renamed.txt").read_text(), "1")

    def test_multiple_uploads_need_a_directory(self):
        rc, requests, error = self.upload("C:/a.txt", "D:/b.txt", "renamed.txt")
        self.assertNotEqual(rc, 0)
        self.assertEqual(requests, [])
        self.assertIn("multiple files need a destination directory", error)

    def test_nonwindows_source_before_last_is_an_error(self):
        for src in ["report.txt", "relative/report.txt", "~/Desktop/a", str(self.home / "a"), "C:relative"]:
            with self.subTest(src=src):
                rc, requests, error = self.upload(src, ".")
                self.assertNotEqual(rc, 0)
                self.assertEqual(requests, [])
                self.assertIn("full Windows path", error)

    def test_removed_bare_and_home_sources(self):
        for src in ["report.txt", "~/Desktop/a", str(self.home / "a"), "~"]:
            with self.subTest(src=src):
                rc, requests, error = self.upload(src)
                self.assertNotEqual(rc, 0)
                self.assertEqual(requests, [])
                self.assertIn("at least one Windows source", error)

    def test_removed_to_option(self):
        result = self.run_dl("--to", "C:/Users/you/Desktop", "a")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(values(result.stdout, "dl_fetch"), [])
        self.assertIn("--to is not supported", result.stderr.decode())
        rc, requests, error = self.upload("C:/a.txt", "--to", ".")
        self.assertNotEqual(rc, 0)
        self.assertEqual(requests, [])
        self.assertIn("--to is not supported", error)

    def test_picker_is_only_bare_up(self):
        rc, requests, error = self.upload()
        self.assertEqual(rc, 0, error)
        self.assertEqual(len(requests), 1)
        self.assertEqual(requests[0].split("\n")[1], "")

    def test_outside_wezterm_prints_scp_without_requesting(self):
        rc, requests, error = self.upload("C:/My files/a.txt", ".", laptop=False)
        self.assertEqual(rc, 0, error)
        self.assertEqual(requests, [])
        self.assertIn("scp ", error)
        self.assertIn("C:/My files/a.txt", error)
        self.assertFalse((self.home / ".cache/up").exists())

    def test_confirmation_cancel_stops_remaining_uploads(self):
        rc, requests, error = self.upload("C:/a.txt", "D:/b.txt", answer="cancel")
        self.assertNotEqual(rc, 0)
        self.assertEqual(len(requests), 1)
        self.assertIn("cancelled", error)
        self.assertFalse(list((self.home / ".cache/up").iterdir()))

    def test_ssh_revision_identifies_wezterm_without_term_program(self):
        rc, requests, error = self.upload("C:/a.txt", laptop="ssh")
        self.assertEqual(rc, 0, error)
        self.assertEqual(len(requests), 1)

    def test_download_validates_the_whole_batch(self):
        for bad in ["missing", "home", "C:UsersyouDesktop"]:
            with self.subTest(bad=bad):
                result = self.run_dl("a", bad)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(values(result.stdout, "dl_fetch"), [])

    def test_stripped_windows_backslashes_have_quote_guidance(self):
        rc, requests, error = self.upload("C:Usersyoufile.txt")
        self.assertNotEqual(rc, 0)
        self.assertEqual(requests, [])
        self.assertIn("quote", error)
        self.assertIn("drop", error)
        self.assertNotIn("bare up", error)

    def test_laptop_revision_mismatch_warns_for_download_and_upload(self):
        revision = re.search(r"local CONFIG_REVISION = '([0-9a-f]+)'", (ROOT / "configs/wezterm.lua").read_text())[1]
        for laptop_revision in ["old123", revision]:
            with self.subTest(revision=laptop_revision):
                self.env["LC_TAFK_WEZTERM"] = laptop_revision
                result = self.run_dl("a", "b")
                self.assertEqual(result.returncode, 0)
                rc, requests, error = self.upload("C:/a.txt", laptop="ssh")
                self.assertEqual(rc, 0, error)
                for command, text in [("dl", result.stderr.decode()), ("up", error)]:
                    with self.subTest(command=command):
                        if laptop_revision != revision:
                            self.assertIn("WezTerm config differs from this host's", text)
                            self.assertIn("dl --wezterm", text)
                            self.assertIn("palette", text)
                        else:
                            self.assertNotIn("WezTerm config differs", text)

    def test_tmux_revision_prefers_live_value_and_falls_back_to_pane(self):
        revision = re.search(r"local CONFIG_REVISION = '([0-9a-f]+)'", (ROOT / "configs/wezterm.lua").read_text())[1]
        tools = self.work / "tmux-tools"
        tools.mkdir()
        stub = tools / "tmux"
        stub.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$TMUX_CALLS"\n'
                        'printf "%s\\n" "$TMUX_TEST_VALUE"\nexit "$TMUX_TEST_STATUS"\n')
        stub.chmod(0o755)
        self.env.update(PATH=f"{tools}:{self.env['PATH']}", TMUX="test-session",
                        TMUX_CALLS=str(self.work / "tmux-calls"))
        (self.work / "tmux-calls").write_text("")
        for pane, live, status, warning in [
                ("stale-pane", f"LC_TAFK_WEZTERM={revision}", "0", False),
                (revision, "LC_TAFK_WEZTERM=newer-laptop", "0", True),
                ("", "LC_TAFK_WEZTERM=newer-laptop", "0", True),
                ("stale-pane", "-LC_TAFK_WEZTERM", "0", True),
                ("stale-pane", "", "0", True),
                ("stale-pane", "", "1", True),
                (revision, "", "1", False),
                (revision, "LC_TAFK_WEZTERM=", "0", False)]:
            with self.subTest(pane=pane, live=live, status=status):
                self.env.update(LC_TAFK_WEZTERM=pane, TMUX_TEST_VALUE=live, TMUX_TEST_STATUS=status)
                result = self.run_dl("a", "b")
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                rc, requests, error = self.upload("C:/a.txt")
                self.assertEqual(rc, 0, error)
                self.assertEqual(len(requests), 1)
                for text in [result.stderr.decode(), error]:
                    self.assertEqual("WezTerm config differs" in text, warning, text)
                    self.assertNotIn("config is older", text)
        self.assertEqual((self.work / "tmux-calls").read_text().splitlines(),
                         ["show-environment LC_TAFK_WEZTERM"] * 16)

    def test_stripped_download_destination_message(self):
        result = self.run_dl("a", "C:UsersyouDesktop")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Windows path", result.stderr.decode())
        self.assertNotIn("source", result.stderr.decode())
        self.assertEqual(values(result.stdout, "dl_fetch"), [])

    def test_missing_upload_directory_has_a_directory_error(self):
        rc, requests, error = self.upload("C:/a", "D:/b", "missing/")
        self.assertNotEqual(rc, 0)
        self.assertEqual(requests, [])
        self.assertIn("no such directory", error)

    def test_scp_fallback_converts_parser_only_windows_forms(self):
        for src in ["/C:/My files/a.txt", "file:///C:/My%20files/a.txt"]:
            with self.subTest(src=src):
                rc, requests, error = self.upload(src, laptop=False)
                self.assertEqual(rc, 0, error)
                command = error.split("scp ", 1)[1].strip()
                self.assertEqual(shlex.split(command)[0], "C:/My files/a.txt")
        result = self.run_dl("a", "file:///C:/My%20files")
        self.assertEqual(result.returncode, 0)
        command = result.stderr.decode().split("scp ", 1)[1].strip()
        self.assertEqual(shlex.split(command)[-1], "C:/My files")

    def test_fallback_requires_no_python_on_the_shell_only_install(self):
        tools = self.work / "tools"
        tools.mkdir()
        for name in ["dirname", "readlink", "hostname"]:
            (tools / name).symlink_to(shutil.which(name))
        env = dict(self.env, PATH=str(tools))
        env.pop("TERM_PROGRAM", None)
        result = subprocess.run(["/usr/bin/setsid", "-w", ROOT / "bin/up", "file:///C:/My%20files/a.txt"],
                                cwd=self.work, env=env, capture_output=True, timeout=4)
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertIn("C:/My files/a.txt", result.stderr.decode())

    def test_control_characters_never_enter_requests(self):
        for args in [("C:/a\nb",), ("C:/a", "dest\nname"), ("C:/a", "D:/b\n")]:
            with self.subTest(args=args):
                rc, requests, error = self.upload(*args)
                self.assertNotEqual(rc, 0)
                self.assertEqual(requests, [])
                self.assertIn("control character", error)
        result = self.run_dl("a", "C:/bad\nfolder")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(values(result.stdout, "dl_fetch"), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
