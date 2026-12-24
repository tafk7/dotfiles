# Git durability

On Git 2.36 and newer, the portable configuration sets `core.fsync = all`
and `core.fsyncMethod = fsync`. Git flushes the objects, the index contents,
and the new contents of a direct ref's lock file. Packs, pack indexes and
bitmaps, and the commit graph are also selected for flushing.

Git then renames the ref's lock file into place without flushing that rename.
After a stop, the branch can still point to the previous commit while the new
commit's objects should remain intact and recoverable. This reasoning covers
ext4 and has not been tested with a real power cut. This is a large improvement
over empty objects, but it does not guarantee that a reported commit remains
the branch tip. If a commit disappears from the branch, look for dangling
commits, inspect the candidate, and give the recovered commit a branch name:

```bash
git fsck --full --no-reflogs
```

For a hash reported as `dangling commit`, use `git show HASH` to inspect it,
then `git branch recovered-commit HASH` to keep it reachable.

Symbolic refs, including `HEAD` on a branch switch, and `.git/config` are not
flushed by these settings. Reflogs are not covered either: every stash except
the newest is recorded only in the stash reflog, so lost reflog entries can
make older stashes unreachable even when their objects are intact.
Uncommitted working-tree files are outside this coverage. The setting applies
to new writes; it does not repair existing corruption or retroactively flush
every existing file.

Durability depends on the filesystem and storage honoring flush requests,
including the controller's write cache. This setting does not protect against
a failed disk and does not replace backups. The `writeout-only` method does
not provide the same assurance, and Git's documented safety equivalence for
`batch` covers specific macOS and Windows filesystems. This configuration uses
full `fsync` on every platform.

Flushes add I/O to `git add`, `git commit`, repacking, and `git status` when it
refreshes the index. In three rounds on a large repository, the median commit
was slower with `all` in every round, by 9.7–16.9 ms. The spread of total
workflow times does not erase that consistently slower median.

Additional warm-cache measurements on Linux/ext4 with Git 2.43.0 compared
`core.fsync=none` with `all`, using `fsync` for both and disabling hooks,
signing, and automatic maintenance. In a small one-file repository, add plus
commit took 13.8 ms off versus 19.7 ms on at the median (p95: 17.4 versus
25.7 ms). Across three rounds of 200 measured operations per setting, round
medians ranged from 13.3–14.2 ms off and 19.2–20.0 ms on. Adding 1,000 distinct
new 1 KiB files took a median 0.370 s off versus 1.469 s on; the three-trial
ranges were 0.359–0.375 s and 1.457–1.547 s. These timings exclude file writes
and repository setup. Bulk staging has a substantial cost; other repositories
and storage can differ.

Older Git versions need an upgrade for this coverage. Setup preserves local
configuration: a setting in `~/.gitconfig.local` or a repository's config can
override this default. Check the settings Git actually uses from inside the
repository:

```bash
git --version
git config --show-origin --get core.fsync
git config --show-origin --get core.fsyncMethod
```

See Git's [core.fsync documentation](https://git-scm.com/docs/git-config#Documentation/git-config.txt-corefsync)
for the individual components and methods.
