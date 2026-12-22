# Dotfiles architecture

This repository supports Ubuntu 22.04/24.04/26.04 on x86_64, Ubuntu
24.04/26.04 on aarch64, and WSL2 on Windows 11. Package tier, optional features,
platform, and architecture are separate decisions.

## Runtime layers

```text
Layer 0: entry/profile.sh -> shell/env.sh -> ~/.shell.env -> ~/.shell.env.d/*.sh
         -> shell/env-runtime.sh
  locale, XDG paths, PATH, editor, machine settings, project environment
  safe for startup-reading non-interactive Bash and Zsh

Layer 1: shell/init.sh
  shell options, history, completion, aliases/functions, prompt fallback

Layer 2: optional/default features
  WSL adapter and independently installed agent-badge plugins
```

Login Bash follows `.bash_profile -> .bashrc -> .profile`. Non-login
interactive Bash follows `.bashrc -> .profile`. A startup-reading
non-interactive Bash stops after Layer 0; plain `bash -c` and Bash shebangs do
not read these files.

Interactive initialization consumes a process-bound marker from the profile,
so each startup checks environment freshness once. The marker is never exported
and is removed before loading interactive tools. Children still check their
inputs; `reload` and `reload --soft` check again. Directly sourcing
`shell/init.sh` without a pending profile handoff also checks freshness.

Zsh always reads `.zshenv`, which loads Layer 0, and reads `.zshrc` only for
interactive sessions. The POSIX baseline's `_DOTFILES_BASE_ENV` guard and the
environment layer's `_DOTFILES_ENV_FINGERPRINT` are exported so nested shells
reuse an unchanged environment; `tmux.conf` drops the startup markers from
the server's global environment, so every new pane computes
its own. Layer 0 does not resolve themes, query tmux, define public
interactive commands, or remove externally owned functions.

Startup locates the checkout (`DOTFILES_DIR`) in this order; a checkout is
valid when `$DOTFILES_DIR/shell/env.sh` exists:

1. the `.bashrc` or `.zshenv` symlink, when it resolves to a valid checkout;
2. an inherited, valid `DOTFILES_DIR`;
3. the recorded `install-path`;
4. `~/dev/dotfiles`.

Step 1 lives in `entry/bash.sh` and `entry/zshenv`; steps 2–4 live once, in
`entry/profile.sh`. An inherited value never overrides a resolvable symlink, so
a test HOME linked to a worktree, or a new tmux pane after a checkout switch,
uses the linked checkout.

Variables dotfiles owns (`EDITOR`, `PROJECTS_DIRS`, `RIPGREP_CONFIG_PATH`,
`PAGER`, `LESS`, and the telemetry switches `GH_TELEMETRY=false`,
`PI_TELEMETRY=0` and `ORT_DISABLE_TELEMETRY=1`) resolve in three layers, each overriding the one before: the
repo default, `~/.shell.env` followed by `~/.shell.env.d/*.sh` in filename
order, then an allowed `.envrc`. An inherited value
never wins over them when the layer recomputes.

The optional machine fragment directory accepts readable regular `*.sh` files
(including symlinks to such files). Like `~/.shell.env`, fragments are reread
when their inputs change. They contain only
environment setup (exports and PATH), with no functions, aliases, output or
prompts. Both `reload` and `reload --soft` clear the fingerprint and reread them.
Startup deduplicates PATH, retaining the first occurrence; see the
[PATH fragment example](customization.md#local-overrides).

The fingerprint contains the checkout path and Git revision plus each readable
machine environment input's path and mtime (including subsecond precision).
It contains no input values. Git refs are read with shell builtins, including
packed refs and worktrees. Copies without Git metadata include the layer files
instead. Bash and Zsh use the same metadata format. Writes within a filesystem
clock tick can share an exact mtime, so recent inputs remain racy as described
below. Once an input has aged and its reference is published, an edit retaining
that exact mtime is not detected until `reload` or a fresh process tree, even if
its size changes. This includes tools preserving timestamps and filesystems
whose clock resolution is coarser than the publication margin.

The metadata cache lives in `${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v4/`.
Its `current` index identifies the checkout, HOME, revision and
ordered input names, then names one immutable empty reference per input. Each
reference name records the timestamp; its mtime is the captured input mtime.
For a symlinked input, or a fragment reached through a symlinked environment
directory, the name also records the target's device and inode. A companion
cache symlink points to the captured resolved target. Matching uses builtin
`-ef` to detect a retarget even when the two files have identical mtimes.
The cache contains no input values and is never sourced as shell code.
The fingerprint helper contains only discovery and matching checks. Timestamp
capture, the racy-window clock and symlink resolution share the cache file with
the writer; that file is sourced only on a miss. Audit discovery calls capture
but never calls the writer. Index hits parse neither; an inherited skip after a
metadata miss loads capture and runs one `stat`.

Cache states and transitions:

- **Matching:** read one index snapshot, compare the current name list and
  revision, and check reference existence and input/reference mtime with builtin
  `-nt` in both directions. This detects preserved older or newer timestamps
  from `cp -p`. Input content is not read to validate freshness. No process is
  started and no file is written. Matching inherited fingerprints skip composition.
- **Fresh tree:** matching references still need no writes or external commands;
  the environment composes because there is no matching inherited fingerprint.
- **Stale, missing or corrupt index:** collect nanosecond timestamps with
  one batched `stat`. If the resulting fingerprint matches the inherited one,
  composition still skips, even with an unwritable cache. Otherwise compose,
  then publish a replacement index. Unchanged
  references are reused. Missing/changed references are created in a private
  staging directory, assigned the **captured** timestamp, and atomically moved
  to immutable names. The complete index is published by one atomic rename.
  Wrong identities or versions, incomplete/extra records, foreign reference
  paths, a symlinked or foreign-owned index, and malformed names cause a miss,
  never an unchecked skip. Reference names are validated together, once per snapshot.
- **Racy input:** if an input's integer mtime is within one second of capture
  time in either direction, do not publish an index. This covers a full
  one-second filesystem tick (the conservative integer comparison can defer
  publication for almost two seconds). New shells compose until the input
  ages. Their fingerprint includes a racy marker for that shell's lifetime,
  so **each direct child** rereads its inputs even after they age. This avoids
  inheriting partial content from a save. Grandchildren can skip once their
  parent has the aged fingerprint. Start a new shell or reload after the input
  has aged past the margin to clear the marker; `dotfiles verify` lists stale
  running shells. No prompt hook clears it automatically. The window uses the
  local clock; if no builtin clock is available, inputs remain racy.

Readers hold one opened index while writers publish complete snapshots. An edit
after capture leaves an old reference, so the next shell detects it; copying the
live input's timestamp instead would hide that race. Concurrent writers may
publish different snapshots, but each reader validates against live inputs.
A lost publication race costs a metadata check. Missing references or cache
write failures fall back to `stat`; equal inherited fingerprints still skip
composition. A symlink target is resolved before composition and its captured
device/inode is checked before publishing its companion cache link, so a
retarget during capture cannot label a different target with the old identity.
Companion links and references are moved before the complete index is published.
Old immutable references are retained to avoid invalidating readers; concurrent
writers can each leave references for the same change. Deleting the cache is
safe and forces reconstruction. The fast path trusts reference files and their
companion links; someone able to replace them in the user's cache can hide later
edits, for example by replacing a reference with a link to its input. Keep the
cache private, as with the machine input files themselves.
Metadata checks are snapshots, so an edit after a shell's last check reaches the
next shell. The index uses length-prefixed input names and delimited reference
names, so input names may contain spaces, newlines or delimiters. It is read to
EOF in one snapshot with Bash's builtin read or zsh/mapfile; embedded NUL bytes
or truncated records are corrupt. Zsh falls back to read if the module is
unavailable or the caller already owns an ordinary mapfile parameter. A module
loaded for this read is unloaded immediately afterwards.
Environment fragments should be small text files.

The separate POSIX `_DOTFILES_BASE_ENV` guard remains once per process tree.
A checkout update that changes its locale, PAGER or LESS defaults requires
`reload` or a fresh tree to apply those defaults. Machine-input overrides of
those variables still follow the environment fingerprint.

Matching fingerprints skip composition. A changed input, new or removed fragment,
updated checkout, or missing inherited fingerprint triggers a refresh, even under
a long-lived parent. The layer exports `_DOTFILES_BASE_PATH` (PATH before its first
run) and `_DOTFILES_ENV_PATH` (its composed PATH). Refreshes rebuild from the base,
then preserve inherited additions absent from the previous output at their prior
positions. A harness-prepended directory therefore stays first, while repeated
refreshes do not stack the layer's entries. A refresh restores directories a
harness removed from the recorded base or layer output. Removing an export
line or a fragment does not unset its non-PATH variables in an already-loaded
parent or its children, including secret-looking variables. They persist until
a fresh process tree; the layer does not track or unset their names. Write
machine inputs idempotently: every refresh applies them to inherited non-PATH
values, so blindly prepending to another variable can stack entries.
Parents from older versions have no recorded base: their first refresh adopts
their inherited PATH as the base, so retiring old PATH entries may need a fresh tree.
tmux panes also adopt the server's composed PATH as their base because tmux
clears the PATH markers. A removed fragment's PATH entry can remain in new
panes until `dotfiles refresh` updates the server environment.

Inside an already-active direnv scope, a fingerprint miss defers composition.
Rebuilding there would overwrite project exports and invalidate direnv's restore
base. The inherited project environment stays in effect. A shell starting outside
the scope lets direnv unload it, then refreshes the machine layer. A parent without
active direnv gets fresh machine inputs followed by the allowed project environment.

Project activation follows shell startup semantics: `zsh -c` refreshes direnv
through `.zshenv`; plain `bash -c` reads no dotfiles and inherits its parent's
environment, while `bash -lc` refreshes through the login chain.

`dotfiles verify` includes a read-only **Shell inputs** audit: user files and tool
directories/fragments, their layer and `# owner: NAME` header, links into Git
checkouts, literal by-name double sources, environment fragments that appear to
define functions/aliases or print, and secret-looking variable names. It never
executes these inputs or prints variable values. Text checks are conservative;
dynamic shell code and indirect sources may need manual review. Inherited
secret-looking names without a known input are reported with an unknown owner.

On Linux the audit also names this user's processes, running for at least a minute
under the same HOME, whose inherited fingerprint is stale (or whose only marker is
the old load guard). `/proc` exposes the environment at exec, so these are parent
processes' inherited states; interactive running shells are checked using their
own load records. The report distinguishes running shells needing reload, parents
whose new shells refresh automatically, and refreshes deferred under active direnv.
Unreadable/exited processes are advisory limits. All shell audit findings are
advisory and do not make verification fail.

## Installation dimensions

The cumulative package tiers are `config -> bash -> dev -> work`; work includes
Docker, NVM and pinned Node, rustup and the pinned Rust toolchain, elan for
project-selected Lean toolchains, and, on
native Ubuntu 24.04/26.04, local sbx/KVM readiness.
A bundle installs what the platform supports and skips the rest; an explicit
selection such as `--azure` fails where it does not apply. AI tools, RDP, Tailscale, and
cloud CLIs are orthogonal selections. The theme feature is enabled by default but can
be persistently disabled. Agent-badge is enabled by default when a supported AI
CLI is installed and can be independently disabled.

```bash
./setup.sh --bash
./setup.sh --dev --ai
./setup.sh --bash --no-theme
./setup.sh --ai --no-agent-badge
./setup.sh --full --tail --gcloud
```

Multiple tier flags select the highest tier, independent of argument order.
`--full` always means `--work --ai`; it never enables Tailscale, RDP, or cloud
CLIs. Orthogonal selections retain the config baseline and never promote the
cumulative tier. Component-ledger outcomes retain partial Tailscale failures
without turning later config reconciliation into package installation.

## State and ownership

Durable state lives under
`${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/`:

- `profile`: the machine profile, what dotfiles manages here (tier,
  capabilities, AI CLIs, opt-outs); setup flags only add to it;
- `preferences.tsv`: explicit feature preferences;
- `components.tsv`: observed component status, ownership, version, path, and
  update contract;
- `theme.tsv`: global theme selection;
- `holds.tsv`: receipts for the APT holds setup placed or adopted (sbx), and a
  remembered refusal to adopt someone else's;
- `deployed.tsv`: each config setup deployed (link, rendered file, or merged
  include) with the exact link target or content digest it wrote; the only
  authority for retiring a config whose source left the manifest;
- `changes.tsv`: when an operation last changed what each running consumer
  reads (shell startup, Neovim's config, a component's binary or settings),
  for staleness reports; shells record when they loaded under
  `$XDG_RUNTIME_DIR/dotfiles/shells/`;
- `path-segments`: the PATH entries the last refresh published to tmux;
- `install-path`: fallback checkout discovery for flattened deployments;
- `transactions/`: one journal per interrupted artifact replacement;
- `operation.lock`: the lock a state-changing command holds, with its run id;
- `state.lock`: the flock each read-modify-write of these files holds;
- `backups/`: displaced user configuration.

These files have a version header, contain data only, are validated before use,
and are atomically replaced. Read-modify-write operations hold an flock with a
timeout; the kernel releases it when its holder exits, so no lock goes stale.
Setup reconciles an incomplete artifact journal before starting another
install; verification reports a pending journal as a failure. The checkout is
not the machine-state database.

The machine profile is schema 2: `ai all` selects Claude, Codex and OpenCode;
optional tools are named beside it, such as `all,pi`. Schema 1 profiles are
accepted and converted in memory. Because `all` used to include Pi, a legacy
`all` retains Pi when the ledger records an existing dotfiles-owned Pi
binary (a regular executable file) in its ownership roots, its status is
not `removed`, and Pi was not excluded. Missing, removed or external Pi
is not added. A legacy Pi exclusion is honored and then dropped because
Pi is now optional. Reads, verification and dry runs write nothing; the next
normal profile save persists schema 2. Removing Pi after that save leaves it
installed and does not add it again. Schema 1 was also used briefly after Pi
became optional, so an installed managed Pi beside `all` is treated as intent
to keep it; `dotfiles profile --remove pi` makes stopping management explicit.

## Configuration ownership

`lib/config.sh` maps each source to `target:type:owner`. Base configuration is
always reconciled; tool-owned configuration is only installed when its owner is
present. Symlinks are unchanged on an idempotent rerun, and backups are created
lazily only when real user data is displaced.

Portable Git behavior is rendered to
`${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/gitconfig` and included by the
user's existing `~/.gitconfig`. Identity and machine-local overrides stay in
`~/.gitconfig.local`. Setup writes no identity: `bin/git-profile` writes the
machine default there, and other accounts as profiles under
`~/.config/git/profiles/` that a repository includes from its own config.

## Component registry

`lib/registry.sh` is the shared inventory for setup, verification, update
reporting, and uninstall. Each component is one row in its core table (binary,
installation method, tier, capabilities, platform, architectures, Ubuntu
releases, APT package, and presence check), plus optional override lines for
ownership roots, update contract, uninstall paths where automated removal is
safe, and removal notes. Defaults follow from the method, so a typical eget tool
needs no overrides. The tables are parsed once into `TOOL_*` arrays.
The tier records only cumulative membership. Composable, comma-separated
capabilities record AI, RDP, Tailscale, and cloud membership; the capability
table defines each one's flag, preflight requirements, label, and help. Docker
and sbx are ordinary work-tier components.

Overrides also give each component its `needs` (components or package sets
that must come first), its `policy` (`converge` to the pin, `present` for
package-manager versions, `vendor` for self-updating CLIs), how it installs,
and its `configure` steps. Setup walks one explicit install order of
components and package sets (a tier's APT packages), installing what the run
selects: eget tools in one batch, a component not applicable here recorded as
such, nothing attempted after one of its needs failed, and each component's
configure steps after its install step. The parser rejects an order that
misses a component or puts one before what it needs.

Presence is checked by `tool_is_present` from a typed verify column (`command`,
`runs`, `service-active`, `file-nonempty`, or a named predicate), never by
evaluating stored shell text. Companion executables participate in
installation, verification, and uninstall. Successful installation establishes
ownership; observing or skipping a local binary does not. See the
[ownership and recovery contract](maintenance.md#updates-and-ownership).

Eget downloads are staged and executed before an atomic replacement. Neovim and
tmux also stage their artifacts/builds before replacing the working executable.
APT and moving vendor installers have explicit in-place failure contracts and
are never described as rollback-safe.

Read-only KVM, group, local Docker endpoint, sandbox daemon, systemd, and
Tailscale checks live in `lib/work-host.sh`. Host mutation stays in
`lib/install.sh`; neither layer is sourced during shell startup.

Uninstall requires recorded dotfiles ownership and validates every target
against the component's allowlisted roots. It rejects empty paths, HOME, broad
XDG roots, the checkout, and paths outside ownership.

## Theme feature

The theme feature owns the global theme state and the `@theme_*` and
`pane-colours[]` tmux options. Shells hold no theme state: program configs use
palette colors, and tmux maps them per window (see
[theme-system](theme-system.md)). When disabled, every tmux color resolves to
the terminal default and window themes are removed; program configs are
unchanged and take their colors from the terminal.

`bin/theme-switcher enable|disable` performs the explicit feature transition.
`bin/dotfiles-feature` provides the common feature preference interface.

## Agent-badge

The base tmux configuration has no agent-badge dependency. The Claude and Codex
marketplace packages are self-contained copies generated from `plugins/shared/`
and wire themselves when their session hook runs. Disabling agent-badge unwires
the live tmux fragments without deleting AI configuration or session data.

`bin/agents` lists the agents and goes to them by reading the badge's pane
options (`@cc_pane_state`, `@cc_pane_since`, `@cc_pane_agents`); it changes
none of them, and lists an agent without them as having no state.

## Repository layout

```text
setup.sh, bootstrap.sh         installation entry points
entry/                         shell entrypoints (symlinked to ~/.bashrc etc.)
shell/env*.sh                  Layer 0 implementation
shell/init.sh                  Layer 1 loader
shell/tools/, shell/platform/  interactive aliases/functions and platform adapters
lib/runtime.sh                 side-effect-free command helpers
lib/config.sh                  CONFIG_MAP, APT package groups, pins read from versions.lock
lib/versions.sh                versions.lock parser and validation
lib/registry.sh                component inventory and ownership
lib/state.sh                   persistent state, lock, journal
lib/profile.sh                 the machine profile and its merge rules
lib/operation.sh               the operation lock
lib/outcomes.sh                outcome records and exit precedence
lib/observe.sh                 side-effect-free component observation
lib/install.sh                 host mutation used by setup and installers
lib/configure.sh               configure steps: settings, plugins, services
lib/environment.sh             the managed environment; lib/env-producer.sh computes it
lib/refresh.sh                 refresh of running processes (tmux)
lib/staleness.sh               which shells and programs predate a change
lib/work-host.sh               read-only work-host probes
installers/                    component-specific installation
configs/                       tracked configuration sources
bin/                           user and maintenance commands
themes/                        theme source data
plugins/shared/                agent-badge source of truth
plugins/agent-badge-*/         self-contained marketplace packages
```

## Test and deployment boundary

Automated tests create isolated HOME, XDG, PATH, temporary, and tmux roots.
Host-mutating commands are faked in unit tests. Hook tests use disposable
standalone repositories. Architecture jobs explicitly label ARM checks as
selection-only unless an ARM binary was actually executed.

Development and rollout practice is in [maintenance](maintenance.md). The
rationale behind much of this design is recorded in the completed
[September 2026 improvement plan](history/2026-09-improvement-plan.md).
