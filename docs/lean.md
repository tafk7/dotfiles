# Lean and shared Mathlib builds

The work tier installs [elan](https://github.com/leanprover/elan), Lean's
toolchain manager. Its commands (`elan`, `lean`, `lake`) live in `~/.elan/bin`,
on the environment producer's PATH and in Bash and Zsh login shells, including
shells started with a cleared environment. `dotfiles verify --tier work`
reports elan's version, ownership and command availability without downloading
a Lean toolchain.

```bash
./setup.sh --work
dotfiles apply --only elan            # update/install elan with a work-tier profile
dotfiles apply --only elan --reinstall=elan  # adopt an existing ~/.elan
```

The `apply` commands use the machine's saved work-tier profile. To install only
elan while preserving a lower-tier profile, use
`DOTFILES_KEEP_PROFILE=1 ./setup.sh --work --only elan`.

An existing elan is preserved until explicitly adopted. Adoption and later
updates replace its commands while retaining `~/.elan/settings.toml` and all
installed toolchains. Normal updates warn and keep an owned elan newer than
the pin; explicit adoption or `--reinstall=elan` refuses to downgrade it.
Fresh installs select no default toolchain. Each project commits its own
`lean-toolchain`; elan downloads it when `lean` or
`lake` first needs it. Dotfiles carries no project Lean version.

## Install a Mathlib build

`lean-mathlib` needs Git, Python 3, and elan's `lake` on PATH. Give it an
upstream tag or commit:

```bash
lean-mathlib install <mathlib-tag-or-commit>
lean-mathlib path <full-mathlib-commit>
lean-mathlib list
lean-mathlib remove <mathlib-tag-or-commit>
```

`install` resolves the revision to a full Git commit and fetches
`leanprover-community/mathlib4` into a temporary sibling of
`~/.local/share/lean/mathlib/<commit>`. It runs `lake exe cache get`,
`lake build Mathlib`, and an `import Mathlib` check before removing write
permissions from the tree and renaming it into place. Output from Git and Lake
goes to stderr; stdout contains the installed path. Cache misses can require
compilation; the first install needs network access, disk space and time.

A completed build is reused. A partial build is replaced only after the new
build passes; failures clean up the temporary tree and preserve the existing
directory. Concurrent installs of the same commit wait on the same local file
lock. Different revisions coexist. `list` prints complete commits, one per
line; `path` prints only complete installed builds. Full commits work offline
for lookup and reuse; tags need an upstream lookup. A killed process can leave
a `.build-<commit>-*` temporary directory, even read-only. The next `install` or
`remove` for that commit restores write permission and removes these leftovers
under the same lock, including when reusing a completed build.

`remove` takes the same per-commit lock, restores owner write permission and
removes that build and its temporary leftovers. Removing an absent full commit
succeeds. Removing a tag prints the resolved commit and fails with a diagnostic
if that build is absent: a moved tag can leave the earlier build installed.
Use `list` and remove its full commit to reclaim that build. Paths or symlinks
outside the build root are refused. Stop projects using a build before removing
it; the install/remove lock does not track active project consumers.
Other revisions, Lean toolchains and downloaded cache files are retained.

Read-only permissions prevent accidental edits by concurrent project sessions;
the owning account can still deliberately change permissions or remove a
build. Treat installed builds as immutable, and never run `lake update` in them.

## Require it from a project

Install the desired revision once, then put its printed absolute path in the
project's `lakefile.lean`:

```lean
import Lake
open Lake DSL

package «<package-name>»
require mathlib from "<absolute-path-to-installed-mathlib-commit>"
```

Use the same `lean-toolchain` as the installed Mathlib tree. Match dependency
revisions to Mathlib's `lake-manifest.json`; incompatible revisions can make
Lake try to rebuild the shared tree, which is read-only by design. Commit the
project's configuration using a path convention each machine can reproduce;
replace the placeholders for that machine. Each project/session keeps its own
writable package and build outputs while requiring the shared Mathlib by path.
Run Lake in the project, leaving the shared dependency read-only.

## Updates and recovery

Elan's installer version and both Linux archive checksums are in
`versions.lock`. `dotfiles bump elan [VERSION]` updates those together through
the usual release cool-down and GitHub digest checks. Apply the reviewed pin
with `dotfiles apply --only elan`; `--upgrade` uses the lock's version while
preserving a newer installed elan. An explicit `elan self update` bypasses
that pin; later setup/apply runs warn and keep the newer commands.

Update Mathlib by installing another revision and changing the project's
required path and `lean-toolchain` together. Old builds stay available for
other projects and rollback. If an install fails, fix the reported network,
toolchain or build error and retry the same revision. Roll back a project by
restoring its previous required path and `lean-toolchain`. A deliberate elan
downgrade requires removing only `~/.elan/bin` before applying the previous
dotfiles pin; retain its settings and toolchains. Uninstalling elan's commands
retains its settings, toolchains and Mathlib builds.
