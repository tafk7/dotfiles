"""Offline Mathlib installs, including failures and concurrent publishers."""
import fcntl
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
COMMIT = "a" * 40
OTHER = "b" * 40
GIT_CONTEXT = ('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY',
               'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_COMMON_DIR', 'GIT_NAMESPACE', 'GIT_PREFIX')


class MathlibTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.bin = self.home / "bin"
        self.bin.mkdir()
        self.log = self.home / "calls"
        self.env = dict(os.environ, HOME=str(self.home), PATH=f"{self.bin}:/usr/bin:/bin",
                        CALLS=str(self.log), COMMIT=COMMIT, OTHER=OTHER)
        for name, source in {
            "git": '''#!/usr/bin/python3
import os,sys
from pathlib import Path
a=sys.argv[1:]
if os.environ.get('CHECK_GIT_ENV')=='git':
    assert not any(key in os.environ for key in os.environ['GIT_CONTEXT_KEYS'].split())
with open(os.environ['CALLS'],'a') as f: f.write('git '+repr(a)+'\\n')
if a[0]=='ls-remote':
    if 'missing' in a[-1]: sys.exit(0)
    print(os.environ['OTHER']+'\\trefs/tags/release')
    print(os.environ.get('TAG_COMMIT',os.environ['COMMIT'])+'\\trefs/tags/release^{}')
elif a[0] in ('init','clone'): Path(a[-1]).mkdir(exist_ok=True)
elif a[0]=='remote': Path('.origin').write_text(a[-1])
elif a[0]=='fetch': Path('.commit').write_text(a[-1])
elif a[0]=='rev-parse': print(os.environ['OTHER'] if os.environ.get('WRONG_HEAD') else (Path('.commit').read_text() if Path('.commit').exists() else os.environ['COMMIT']))
elif a[0]=='checkout':
    Path('lean-toolchain').write_text('leanprover/lean4:v0.0.0\\n')
    Path('lake-manifest.json').write_text('{}')
''',
            "lake": '''#!/usr/bin/python3
import os,sys,time
from pathlib import Path
a=sys.argv[1:]
assert 'ELAN_TOOLCHAIN' not in os.environ
if os.environ.get('CHECK_GIT_ENV')=='lake':
    assert not any(key in os.environ for key in os.environ['GIT_CONTEXT_KEYS'].split())
with open(os.environ['CALLS'],'a') as f: f.write('lake '+repr(a)+'\\n')
if os.environ.get('FAIL')==' '.join(a): sys.exit(1)
if a==['exe','cache','get']:
    assert Path('.origin').read_text()=='https://github.com/leanprover-community/mathlib4.git'
    assert Path.cwd().name.startswith('.build-'+Path('.commit').read_text()+'-')
    time.sleep(float(os.environ.get('DELAY','0')))
    p=Path('.lake/build/lib/lean/Mathlib.olean'); p.parent.mkdir(parents=True); p.write_text('cached')
elif a==['build','Mathlib']: assert Path('.lake/build/lib/lean/Mathlib.olean').is_file()
elif a==['env','lean','--stdin']: assert sys.stdin.read()=='import Mathlib\\n'
else: sys.exit(2)
''',
        }.items():
            path = self.bin / name
            path.write_text(source)
            path.chmod(0o755)
        self.tree = self.home / ".local/share/lean/mathlib" / COMMIT

    def call_result(self, *args, ok=True, **env):
        result = subprocess.run([str(ROOT / "bin/lean-mathlib"), *args], env={**self.env, **env},
                                capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, ok, result.stderr)
        return result

    def call(self, *args, ok=True, **env):
        result = self.call_result(*args, ok=ok, **env)
        return result.stdout.strip()

    def tearDown(self):
        for directory, _, files in os.walk(self.home):
            os.chmod(directory, 0o700)
            for name in files:
                path = Path(directory) / name
                if not path.is_symlink():
                    os.chmod(path, 0o600)

    def test_resolve_reuse_path_list_and_read_only(self):
        self.assertEqual(self.call("install", "release"), str(self.tree))
        before = self.log.read_text()
        self.assertEqual(self.call("install", COMMIT), str(self.tree))
        self.assertEqual(self.log.read_text(), before)
        self.assertEqual(self.call("path", COMMIT), str(self.tree))
        self.assertEqual(self.call("path", "release"), str(self.tree))
        self.assertEqual(self.call("list"), COMMIT)
        for path in [self.tree, *self.tree.rglob("*")]:
            self.assertFalse(path.stat().st_mode & 0o222, path)

    def test_partial_and_failed_builds(self):
        self.tree.mkdir(parents=True)
        (self.tree / "partial").write_text("unfinished")
        self.tree.chmod(0o500)
        self.call("path", COMMIT, ok=False)
        self.call("install", COMMIT, FAIL="build Mathlib", ok=False)
        self.assertEqual(self.call("list"), "")
        self.assertTrue((self.tree / "partial").exists())
        self.assertEqual(list(self.tree.parent.glob(".build-*")), [])
        self.call("install", COMMIT)
        self.assertFalse((self.tree / "partial").exists())
        (self.tree / ".lake/build/lib/lean").chmod(0o700)
        (self.tree / ".lake/build/lib/lean/Mathlib.olean").unlink()
        self.call("install", COMMIT)
        self.assertEqual(self.log.read_text().count("lake ['exe', 'cache', 'get']"), 3)

    def test_cache_and_import_failures(self):
        for step in ("exe cache get", "env lean --stdin"):
            self.call("install", COMMIT, FAIL=step, ok=False)
            self.assertFalse(self.tree.exists())
            self.assertEqual(list(self.tree.parent.glob(".build-*")), [])

    def test_bad_revision_and_wrong_checkout(self):
        self.call("install", "--evil", ok=False)
        self.call("install", "missing", ok=False)
        self.call("install", COMMIT, WRONG_HEAD="1", ok=False)
        self.assertFalse(self.tree.exists())
        self.call("path", OTHER, ok=False)

    def test_abbreviated_commit_and_toolchain_override(self):
        self.assertEqual(self.call("install", COMMIT[:8], ELAN_TOOLCHAIN="unrelated"), str(self.tree))

    def test_git_context_is_cleared_for_git_and_lake(self):
        context = {key: str(self.home / 'unrelated') for key in GIT_CONTEXT}
        for command in ('git', 'lake'):
            with self.subTest(command=command):
                self.call('install', 'release', CHECK_GIT_ENV=command,
                          GIT_CONTEXT_KEYS=' '.join(GIT_CONTEXT), **context)
                self.call('remove', COMMIT)

    def test_real_git_preserves_inherited_repository(self):
        # Rewrite the upstream URL to a tiny local repository: real Git, no network.
        (self.bin / 'git').unlink()
        (self.bin / 'git').symlink_to('/usr/bin/git')
        self.env = {key: value for key, value in self.env.items() if not key.startswith('GIT_')}
        self.env.update(GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL=str(self.home / 'gitconfig'),
                        GIT_AUTHOR_NAME='Test', GIT_AUTHOR_EMAIL='test@example.invalid',
                        GIT_COMMITTER_NAME='Test', GIT_COMMITTER_EMAIL='test@example.invalid')

        def real_git(*args, cwd=None):
            return subprocess.check_output(['/usr/bin/git', *args], env=self.env, cwd=cwd,
                                           text=True, stderr=subprocess.PIPE).strip()

        source = self.home / 'source'
        victim = self.home / 'unrelated'
        for repo, filename, content in ((source, 'lean-toolchain', 'leanprover/lean4:v0.0.0\n'),
                                        (victim, 'keep', 'existing work\n')):
            real_git('init', '--quiet', '--initial-branch=main', str(repo))
            (repo / filename).write_text(content)
            real_git('add', '.', cwd=repo)
            real_git('commit', '--quiet', '-m', 'Initial fixture', cwd=repo)
        commit = real_git('rev-parse', 'HEAD', cwd=source)
        real_git('tag', 'release', cwd=source)
        self.env.update(GIT_CONFIG_COUNT='2', GIT_CONFIG_KEY_0=f'url.{source}.insteadOf',
                        GIT_CONFIG_VALUE_0='https://github.com/leanprover-community/mathlib4.git',
                        GIT_CONFIG_KEY_1='protocol.file.allow', GIT_CONFIG_VALUE_1='always')
        (self.bin / 'lake').write_text('''#!/usr/bin/python3
import os,subprocess,sys
from pathlib import Path
assert not any(key in os.environ for key in os.environ['GIT_CONTEXT_KEYS'].split())
assert Path(subprocess.check_output(['git','rev-parse','--show-toplevel'],text=True).strip())==Path.cwd()
if sys.argv[1:]==['exe','cache','get']:
    p=Path('.lake/build/lib/lean/Mathlib.olean'); p.parent.mkdir(parents=True); p.write_text('cached')
elif sys.argv[1:]==['env','lean','--stdin']: assert sys.stdin.read()=='import Mathlib\\n'
''')

        def snapshot():
            return {str(path.relative_to(victim)): path.read_bytes()
                    for path in victim.rglob('*') if path.is_file()}

        before = snapshot()
        context = dict(GIT_DIR=str(victim / '.git'), GIT_WORK_TREE=str(victim),
                       GIT_INDEX_FILE=str(victim / '.git/index'))
        tree = self.tree.parent / commit
        self.assertEqual(self.call('install', 'release', GIT_CONTEXT_KEYS=' '.join(GIT_CONTEXT),
                                   **context), str(tree))
        self.assertTrue((tree / '.git').is_dir())
        self.assertEqual(snapshot(), before)

    def test_revisions_coexist(self):
        self.call("install", COMMIT)
        other = self.tree.parent / OTHER
        self.assertEqual(self.call("install", OTHER), str(other))
        self.assertEqual(self.call("list"), COMMIT + "\n" + OTHER)
        self.assertEqual(self.call("path", COMMIT), str(self.tree))

    def test_symlink_target_is_preserved(self):
        external = self.home / 'external'
        external.mkdir()
        (external / 'keep').write_text('keep')
        self.tree.parent.mkdir(parents=True)
        self.tree.symlink_to(external, target_is_directory=True)
        self.call('install', COMMIT, ok=False)
        self.call('remove', COMMIT, ok=False)
        self.assertEqual((external / 'keep').read_text(), 'keep')
        self.assertTrue(self.tree.is_symlink())

    def test_remove_read_only_build_is_idempotent(self):
        self.call('remove', COMMIT)
        self.assertFalse(self.tree.parent.exists())
        self.call('install', COMMIT)
        self.call('remove', COMMIT)
        self.assertFalse(self.tree.exists())
        self.assertEqual(self.call('list'), '')
        self.call('remove', COMMIT)
        self.call('install', COMMIT)
        self.assertTrue(self.tree.exists())
        self.call('remove', 'release')
        self.assertFalse(self.tree.exists())

    def test_remove_refuses_paths_outside_root(self):
        outside = self.home / 'outside'
        outside.mkdir()
        (outside / 'keep').write_text('keep')
        self.call('remove', str(outside), ok=False)
        self.call('remove', '../outside', ok=False)
        self.assertEqual((outside / 'keep').read_text(), 'keep')

    def test_remove_reports_moved_or_absent_tag(self):
        self.call('install', 'release')
        moved = self.call_result('remove', 'release', TAG_COMMIT=OTHER, ok=False)
        self.assertEqual(moved.stdout.strip(), OTHER)
        self.assertIn(f'Mathlib {OTHER} is not installed', moved.stderr)
        self.assertTrue(self.tree.exists())
        self.assertEqual(self.call('remove', 'release'), COMMIT)
        absent = self.call_result('remove', 'release', ok=False)
        self.assertEqual(absent.stdout.strip(), COMMIT)
        self.assertIn(f'Mathlib {COMMIT} is not installed', absent.stderr)
        self.call('remove', COMMIT)

    def stale_build(self, commit):
        self.tree.parent.mkdir(parents=True, exist_ok=True)
        tree = Path(tempfile.mkdtemp(prefix=f'.build-{commit}-', dir=self.tree.parent))
        (tree / 'partial').write_text('interrupted before publication')
        (tree / 'partial').chmod(0o400)
        tree.chmod(0o500)
        return tree

    def test_stale_read_only_builds_recovered(self):
        other = self.stale_build(OTHER)
        for command, installed in (('install', False), ('install', True),
                                   ('remove', True), ('remove', False)):
            with self.subTest(command=command, installed=installed):
                self.assertEqual(self.tree.exists(), installed)
                stale = self.stale_build(COMMIT)
                self.call(command, COMMIT)
                self.assertFalse(stale.exists())
                self.assertEqual(self.tree.exists(), command == 'install')
                self.assertEqual(list(self.tree.parent.glob(f'.build-{COMMIT}-*')), [])
                self.assertEqual((other / 'partial').read_text(), 'interrupted before publication')
                self.assertFalse(other.stat().st_mode & 0o222)

    def test_stale_cleanup_waits_for_commit_lock(self):
        self.call('install', COMMIT)
        for command in ('install', 'remove'):
            stale = self.stale_build(COMMIT)
            with (self.tree.parent / '.locks' / COMMIT).open('a') as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                process = subprocess.Popen([str(ROOT / 'bin/lean-mathlib'), command, COMMIT],
                                           env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                try:
                    time.sleep(0.2)
                    self.assertIsNone(process.poll())
                    self.assertTrue(stale.exists())
                finally:
                    fcntl.flock(lock, fcntl.LOCK_UN)
                _, error = process.communicate(timeout=15)
                self.assertEqual(process.returncode, 0, error)
                self.assertFalse(stale.exists())

    def test_remove_waits_for_build_lock(self):
        self.call('install', COMMIT)
        with (self.tree.parent / '.locks' / COMMIT).open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            process = subprocess.Popen([str(ROOT / 'bin/lean-mathlib'), 'remove', COMMIT],
                                       env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                time.sleep(0.2)
                self.assertIsNone(process.poll())
                self.assertTrue(self.tree.exists())
            finally:
                fcntl.flock(lock, fcntl.LOCK_UN)
            _, error = process.communicate(timeout=15)
            self.assertEqual(process.returncode, 0, error)
            self.assertFalse(self.tree.exists())

    def test_concurrent_install(self):
        command = [str(ROOT / "bin/lean-mathlib"), "install", COMMIT]
        first = subprocess.Popen(command, env={**self.env, "DELAY": "0.3"},
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        second = subprocess.Popen(command, env=self.env, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True)
        for process in (first, second):
            out, err = process.communicate(timeout=15)
            self.assertEqual(process.returncode, 0, err)
            self.assertEqual(out.strip(), str(self.tree))
        self.assertEqual(self.log.read_text().count("lake ['exe', 'cache', 'get']"), 1)


if __name__ == "__main__":
    unittest.main()
