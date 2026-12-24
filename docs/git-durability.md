# Git durability

On Git 2.36 and newer, the portable configuration sets `core.fsync = all`
and `core.fsyncMethod = fsync`. Git requests full storage flushes when it
creates or modifies loose objects, packs, refs, the index, pack indexes and
bitmaps, and the commit graph. A successful commit waits for the flushes of
the data it writes. This adds disk I/O to commands such as `git add`,
`git commit`, and repacking; the cost depends on the repository and storage.

The index is covered, so staging also flushes its new objects and index.
Uncommitted working-tree files are not covered. Reflogs are not a component
selected by `core.fsync`. The setting applies to new writes; it does not
repair existing corruption or retroactively flush every existing file.

Durability depends on the filesystem and storage honoring flush requests,
including the controller's write cache. This setting does not protect against
a failed disk and does not replace backups. The `writeout-only` method does
not provide the same assurance, and Git's documented safety equivalence for
`batch` covers specific macOS and Windows filesystems. This configuration uses
full `fsync` on every platform.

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
