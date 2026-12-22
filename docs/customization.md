# Customization

Most extensions are table entries in `lib/config.sh` or `lib/registry.sh`;
`setup.sh`, `dotfiles verify`, `bin/uninstall-tool`, and `bin/cheatsheet` read those
tables, so they pick up a new entry without code changes. Setup installs the
selected entries of the registry's install order (`_REGISTRY_ORDER`), so a new
component also needs a place there, after everything its `needs` names; the
help text's tool lists come from the same tables. See
[architecture](architecture.md) for how the pieces fit together.

## Adding an APT package

Add it to the appropriate `PACKAGES` group in `lib/config.sh`. The bash tier is
sudo-free, so tier-owned APT packages start at dev. A tier's groups install as
its package set (`install_package_set` in `lib/install.sh`; the `packages:dev`
and `packages:work` entries of the install order):

- `dev`: core, development, languages, terminal, diagramming (plus wsl on WSL),
  before the components that need them (zsh, tmux)
- `work`: the Python headers and venv module
- the rdp group installs with xrdp (`install_rdp_packages`), which preseeds
  the display-manager answer first

## Adding a binary tool (eget)

1. Add a pinned release block to `eget.toml`:
   ```toml
   ["owner/repo"]
   tag = "v1.2.3"
   asset_filters = [".tar.gz", "gnu"]
   ```
   Filters must leave exactly one asset for each supported architecture. Then
   run `dotfiles bump --refresh`: it records the release's asset lists and
   writes the tool's `versions.lock` rows (later tag moves use
   `dotfiles bump mytool [TAG]`): the exact asset, its SHA-256, the file to extract, and that file's
   SHA-256 per architecture. Setup downloads exactly that without asking the
   GitHub API, and treats the tool as current only while its binary's SHA-256
   matches. Commit all three.
2. Add one row to the core table in `lib/registry.sh`, and the name to the
   install order among the other eget tools:
   ```text
   # name   binary  method  tier  capabilities  platform  arches  ubuntu  apt  verify
   mytool   -       eget    bash  -             -         -       -       -    -
   ```
   `-` takes the documented default; eget tools are owned under `~/.local/bin`
   with the staged-release contract automatically. Capability-only tools put
   `-` in the tier column and name their capability instead. Add an override
   line (`mytool eget-repo owner/repo`, `mytool companions extra`) only when
   the tool name differs from the repository basename or the release ships
   extra executables.
3. Run `./setup.sh --bash` so selection, staging, and ownership recording apply.
   Direct `eget --download-all` bypasses all three.

## Adding a tool with a custom installer

1. Create `installers/install-mytool.sh` with `set -euo pipefail`. Exit `0` when
   installed or updated, `2` when already current, and `1` on failure. Right
   after sourcing `lib/install.sh`, branch on `--observe` to
   `observe_component mytool` and exit, before any provisioning: observation
   reports what is installed and must change nothing.

   **Never let a vendor installer edit shell rc files.** `~/.bashrc` and
   `~/.zshrc` are symlinks into this checkout, so an appended PATH block writes
   into the tracked repo. Suppress the edit (`--no-modify-path` for opencode,
   `PROFILE=/dev/null` for NVM, or install into a directory already on PATH as
   for Claude). If the vendor offers no suppression, drive the underlying package
   manager into a controlled prefix instead, as `installers/install-pi.sh` does.
   Take `rc_before="$(rc_snapshot)"` before the vendor step and end with
   `warn_if_rc_changed "$rc_before"`, as the AI installers do.
2. Add a core-table row in `lib/registry.sh` with method `installer`, and
   override lines for its `ownership-roots`, `update-contract`, and any `paths`
   that uninstall may remove. Use verify `runs` when a present launcher can
   still be broken. Name what must come first with `needs` (another component
   or a package set), and set `policy` when versions are not the pin's
   (`vendor` for a self-updating CLI).
3. Add it to the install order after everything it needs. Setup then runs the
   installer whenever the component is selected, skips it where it does not
   apply, and does not attempt it after one of its needs failed in the same
   run. Host configuration that belongs with it (groups, services) goes in
   `configure` override functions, which run after the install step whatever it
   did. Functions called through `if`, `!`, or `||` run without `set -e`, so
   check each required mutation explicitly. The runner records outcomes; never
   record ownership merely because a skipped tool is already present locally.

Host mutations (groups, services) belong in `lib/install.sh`. Read-only
KVM/service/group probes belong in `lib/work-host.sh`, which verification also
uses. Neither is loaded during shell startup.

## Adding an orthogonal capability

Capabilities such as `--tail` or `--aws` compose with any tier. Add a row to
the capability table in `lib/registry.sh` (name, requirements, label, help) and
give the registry components the capability in the core table. The `--NAME`
flag, preflight checks, install selection, help, banner, and summary all come
from the row.

## Adding a config file

Add the source file, then an entry to `CONFIG_MAP` in `lib/config.sh`:

```bash
[your-config]="$HOME/.your-config:symlink:"
[config/your-app]="${XDG_CONFIG_HOME:-$HOME/.config}/your-app:symlink:your-app"
```

The value is `target:type:owner`. Shell rc sources live in `entry/`, everything
else in `configs/`. An empty owner means the config is always linked; a named
owner links it only when that tool is present. Run `./setup.sh --config`.

To stop managing a config, delete its entry (and source). Setup records each
config it deploys in `deployed.tsv`, and retires one whose entry is gone: a
link that still points where setup pointed it is removed, a rendered file that
still has the content setup wrote is moved aside, each with a backup. A target
changed since then is kept and reported once. `bin/diff-config` and
`dotfiles verify` list retirements before setup makes them.

## Adding aliases, functions, and commands

Every `shell/tools/*.sh` file is sourced by `shell/init.sh`; add to the matching
domain file or create a new domain. WSL-only code goes in
`shell/platform/wsl.sh`. Add a row to `shell/shortcuts-index.tsv` so `cheat`
can find it.

`bin/` scripts put a one-line description on line 2. `cheat commands` lists
that line, and most scripts print their header comment as `--help`. Source
`lib/runtime.sh` for `log`/`warn`/`error`, `is_wsl`, `command_exists`,
`verify_binary`, `get_arch`, and `version_gte`. Commit the script executable.

## Local overrides

These untracked files keep machine-specific settings out of the repo:

- `~/.shell.env`: environment only, read by every shell that reads Layer 0,
  including agents' non-interactive shells. It overrides the repo defaults
  for `EDITOR`, `PROJECTS_DIRS`, `RIPGREP_CONFIG_PATH`, `PAGER`, and `LESS`;
  an allowed `.envrc` overrides it in turn. Keep it to plain `export`
  lines: it runs in startup-critical, non-interactive shells.
  Keep assignments idempotent: refreshes reapply them to inherited non-PATH
  values. Blindly prepending to another variable can stack entries.
- `~/.shell.env.d/*.sh`: optional environment fragments, sourced in filename
  order after `~/.shell.env` in Bash and Zsh. Only readable regular files
  (or symlinks to them) are sourced; missing or empty directories are fine.
  These share the environment-only contract: exports and PATH, with no
  functions, aliases, output or prompts. The exported fingerprint lets
  unchanged inputs run once, while edits, additions and removals reach new
  shells under long-lived parents, including agents' `bash -lc`, `zsh -c` and
  SSH command shells. Both `reload` and `reload --soft` reread the main file
  and fragments. An allowed `.envrc` still wins over these machine settings.
  Bash `failglob` and `nullglob` are saved and restored around environment
  discovery. With Bash `set -f` or Zsh `no_glob` in the caller, environment
  fragments do not load; this is a pre-existing limit. With Zsh `csh_null_glob`
  enabled, `reload --soft` can emit
  a "no match" diagnostic when there are no matching fragments; the remaining
  startup continues. The default glob options are quiet.
- `~/.shell.local`: sourced near the end of interactive startup in both shells.
  Gate shell-specific syntax on `$ZSH_VERSION` or `$BASH_VERSION`.
- `~/.shell.local.d/*.sh`: sourced in filename order after `~/.shell.local`.
  They run again on `reload`, so keep them idempotent.
- `CLAUDE_FLAGS`: a stable extension point. The `claude` wrapper
  (`shell/tools/claude.sh`) injects it as separate arguments, so a fragment in
  `~/.shell.local.d/` can export extra flags such as `--plugin-dir`.
- `~/.gitconfig.local`: included last, so it overrides the tracked Git config.
  So does the parked Azure DevOps credential snippet ([work](work.md#cloud-clis)).
- `~/.tmux.local.conf`: sourced at the end of the tmux config, so it
  overrides it. `<prefix> r` reloads it.
- `~/.ssh/config.local`: included first, so its values win. Named files in
  `~/.ssh/config.d/*.conf` follow it.

```bash
# ~/.shell.env
export PROJECTS_DIRS="$HOME/work/acme:$HOME/projects"

# ~/.shell.env.d/10-path.sh (create the directory and file locally)
# owner: example-tool
export PATH="$HOME/example/bin${PATH:+:$PATH}"

# ~/.shell.local
export CODEX_DEFAULT_PROFILE=work     # an explicit -p/--profile still wins
```

Prepend PATH as in the example: startup's PATH cleanup keeps the first
occurrence, so the directory wins even if it was already inherited later on
PATH. Reload rereads the fragment and removes duplicates; nested shells inherit
the exported PATH and skip recomposition when the inputs match. On a refresh,
PATH is rebuilt from its recorded base, preserving additions made afterwards by
a harness at their previous positions. A refresh restores PATH directories
a harness removed from the base or layer output. A removed fragment's PATH
contribution goes away unless it was already in the recorded base. New tmux
panes take the server's composed PATH as base, so removed fragment entries can
remain there until `dotfiles refresh` updates the server environment. Removing
an export line or a fragment leaves its other variables in the loaded parent
and its children until a fresh process tree, including removed secret exports.
When migrating from the old once-per-tree guard, the inherited PATH becomes the
first recorded base; use a fresh tree to retire entries it already contained.

Startup checks a metadata-only cache under
`${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v4/`. Matching shells use builtins
and do not rewrite it; changed inputs rebuild its index and immutable timestamp
references. A corrupt or deleted cache rebuilds automatically. It stores no
fragment values. Files copied with preserved older or newer mtimes still refresh.
Symlink retargets are also checked by target identity. Recent saves remain
uncached for a one-second capture margin because writes within a clock tick
can share an exact mtime. Once an input has aged and its reference is published,
an edit retaining that exact mtime is not detected until `reload` or a fresh
process tree, even if its size changes. Keep the cache private: replacing its
references or companion links can hide edits. Concurrent writers can each
leave references for the same change; deleting the cache safely rebuilds it.
An unwritable cache uses `stat` but still skips equal inherited inputs. See the
[cache design and races](architecture.md#runtime-layers) for details.

A shell loaded inside that recent-save window retains its racy fingerprint
until it is reloaded. Each direct child rereads the inputs; grandchildren can
skip after their parent has the aged fingerprint. Start a new shell or reload
after the input has aged past the margin (up to almost two seconds) to clear it.
`dotfiles verify` lists these stale running shells. Inputs must be idempotent.

An already-active direnv project defers machine-layer refreshes so project
overrides and direnv's restore base stay correct. A shell starting outside the
scope unloads direnv and refreshes the machine inputs. `reload --soft` also
defers inside that scope. A hard reload removes interactive definitions but
inherits exported variables and active direnv state; start a fresh environment
to discard removed exports.

Tools should install fragment **copies**, with a `# owner: NAME` header near the
top, and use one entry point per file. For example, install
`10-example-tool-path.sh` in `~/.shell.env.d/` and interactive conveniences in
`~/.shell.local.d/10-example-tool.sh`. Do not also source them by name from the
user files. The directories remain machine-owned; dotfiles does not install,
rewrite or remove their contents.

`dotfiles verify` checks the resulting agent shell for functions, aliases,
`BASH_ENV` and duplicate PATH entries. Its **Shell inputs** section lists owners
and flags links into checkouts, possible environment-only contract violations,
literal double loads, and secret-looking names (`KEY`, `TOKEN`, `SECRET`,
`PASSWORD`, case-insensitive) without showing values. It also names stale
long-lived parents and reports refreshes deferred under active direnv. These
are advisory findings; input text is inspected without executing it.

The rule: what a program or agent needs goes in `~/.shell.env` or its
fragments; what only a prompt needs goes in `~/.shell.local`. Keep secrets in
restricted files read by the client or its launcher, rather than exporting them
to every shell. `~/.shell.local` and its fragments are interactive
hooks; services, desktop applications, and plain non-interactive shells do not
read them. Plain `bash -c` reads no startup files and inherits the environment
its parent composed.

Employer- or account-specific helpers belong in `~/.shell.local`. A clone
function there pinned to a second GitHub account can be deleted once you use
`gcl -p` (below).

### Git profiles

Setup renders the portable Git config to
`${XDG_CONFIG_HOME:-~/.config}/dotfiles/gitconfig` and includes it from your
existing `~/.gitconfig`, which it never replaces. It sets no identity, and the
portable config sets `user.useConfigOnly`, so a repository without one refuses
to commit instead of guessing `username@hostname`. `git profile`
(`bin/git-profile`) sets the commit email, SSH signing, and SSH key per
account:

```bash
git profile add tafk7 --default   # the machine default, in ~/.gitconfig.local
git profile add work              # a second account, as a profile
git profile use work              # in a repository: commit, sign, push as work
gcl -p work git@github.com:org/repo.git   # clone as work from the first fetch
git profile whoami                # what applies here, and from which file
```

`add` logs in with gh, or uses an account gh already holds (`--user LOGIN`, or
one named like the profile). It offers the account's verified emails, creates
`~/.ssh/id_ed25519_NAME` (or takes `--ssh-key PATH`, or `--ssh-key agent` for
a key the SSH agent holds, such as Bitwarden's through `ssh-bridge`), and
registers the key on GitHub twice, for authentication and for signing, titled
`<hostname>-NAME`. It ends by checking that SSH authenticates as that account.
Each step checks first, so a rerun repairs a partial setup.

A profile is `~/.config/git/profiles/NAME.gitconfig`, and a repository opts in
with one `include.path` line in its `.git/config`, so editing a profile updates
every repository that uses it. The profile's `core.sshCommand` pins its key
(`IdentitiesOnly`, no connection sharing), so the remote stays a plain
`git@github.com:` URL. Profiles hold emails, logins, and key paths, never keys
or tokens; they are untracked and regenerated per machine. `git profile remove
NAME` deletes one and names the GitHub keys to revoke.

The default identity has no `sshCommand`, so its key must be the first one ssh
offers the host: `~/.ssh/id_ed25519`, the agent's key, or an `IdentityFile` in
`~/.ssh/config.local`. gh keeps one active account: `gh pr` in a work
repository acts as whichever account is active, and `whoami` says when that is
not the profile's. The design, its checks, and its limits are in
[git profiles](../issues/git-profiles.md).

### Secrets

The repo tracks no secrets and has no in-repo encryption. Keep credentials in
the untracked files above. To sync them across machines, use a password manager
or `age`/`sops` from `~/.shell.local`; don't commit encrypted blobs here.

### SSH keys: personal vs work

**Personal WSL machine (vault-backed key, nothing on disk).** A password manager
such as Bitwarden serves the Windows `openssh-ssh-agent` pipe, and
`wsl2-ssh-agent` bridges it into WSL as a systemd user service, so every shell,
tmux pane, and agent snapshot sees it from boot.

1. In Windows, enable Bitwarden's SSH agent and disable the Windows "OpenSSH
   Authentication Agent" service. Check with `ssh-add.exe -l`.
2. In WSL, run `./bin/ssh-bridge enable` (or `touch ~/.ssh/use-windows-agent`,
   then `./setup.sh --bash`). Check with `ssh-add -l`.
3. If the relay drops, for example because the vault locked, run
   `ssh-bridge restart`.

The unit is conditional on the marker file, so deleting the marker disables it.
Without systemd, `shell/platform/wsl.sh` starts the bridge from shell startup
instead.

**Work machine (local keys).** Leave the marker absent. The bridge is not
installed and `SSH_AUTH_SOCK` is untouched. Put work host settings in
`~/.ssh/config.local`:

```
Host github.com
    IdentityFile ~/.ssh/work_ed25519
    IdentitiesOnly yes
```

That block pins the default key. A second account on the same host needs a
[profile](#git-profiles), not another block: GitHub takes the first key it
accepts as the account, whatever the repository.

## WezTerm download folders

`DL_DEST` is your default download folder; nil uses Windows' Downloads known
folder. Plain `dl` saves there without a question. Both Windows Downloads
and a configured `DL_DEST`, including their subfolders, remain trusted:
explicit saves there skip the document filename checks and question.
Other destinations must be within your
Desktop, Documents, Pictures, Videos or Music known folders, or inside a root
you add to `DL_FOLDERS`. Windows resolves the known folders on the laptop,
so a Desktop or Documents folder redirected into OneDrive counts. A known
folder redirected onto a network share is skipped, without preventing saves
to Downloads or the other allowed local folders. Folder resolution runs once
per batch. Large batches save in chunks with command lines below 24,000
characters. Plain downloads use one PowerShell process per chunk; document
downloads use one preflight plus one process per saved chunk, with one question
for the entire batch; native short-name expansion runs only for paths
containing `~`.

For example, your `%USERPROFILE%\.wezterm.local.lua` can include:

```lua
return {
  DL_DEST = 'D:\\Downloads',
  DL_FOLDERS = { 'D:\\Reports', 'E:\\Photos' },
}
```

`DL_FOLDERS` is a list of existing full Windows drive paths. An empty list
adds no roots. Entries grant permission to ask about saving inside those
folders and their subfolders; they do not remove the question or file checks.
Set this list yourself on the laptop. Any program on the host can request a
save through terminal output, so the question starts with Cancel and names
the requested destination and files. Multiple files sent together to one
folder get one question for the whole batch. Plain downloads continue while
a question waits. Esc cancels the batch. Opening another transfer or settings
question in that window cancels the unanswered question first and reports
which download files were not saved, or immediately tells the host to cancel
an upload. Other windows keep their own questions. Answering a replaced or
already answered question produces a toast explaining that nothing was saved
or sent. All host-triggered confirmations start with Cancel.

Everywhere outside Downloads/`DL_DEST`, `dl` refuses any path component or
file name starting with `.`, the Documents `WindowsPowerShell` and `PowerShell`
profile trees, and executable/script extensions (case-insensitive):
`.lua .ps1 .psm1 .psd1 .bat .cmd .com .exe .dll .scr .lnk .url .vbs .vbe
.js .jse .wsf .wsh .hta .msi .msp .reg .cpl .scf .library-ms .searchConnector-ms
.pif .appref-ms .jar .chm .msc .settingcontent-ms .application .gadget .ins .isp
.job .mde .mst .psc1 .sct .shb .shs .ws`, plus the name `desktop.ini`. Trailing dots/spaces do not
bypass these checks. System/startup folders, drive roots, junctions,
symbolic links, mount points, and network/device paths are refused even in
configured roots. OneDrive placeholders are allowed; they are not junctions.

Downloads reserve a unique temporary file in the destination and rename it
without replacing an existing name. Normal success or failure removes that
temporary file; a killed WezTerm may leave a `wezterm-dl-*.tmp` file there.

## WezTerm SSH through WSL

Copy `configs/wezterm.lua` unchanged to `%USERPROFILE%\.wezterm.lua`.
Keep machine settings outside dotfiles in `%USERPROFILE%\.wezterm.local.lua`,
a Lua file returning a table:

```lua
return {
  SSH_ROUTE = 'windows', -- 'windows' or 'wsl'
  SSH_WSL_DISTRO = nil, -- nil: default WSL distribution; or 'Ubuntu'
  MAIN_HOST = 'dev', -- your SSH alias, used by the menu, Ctrl+Alt+T and fallback
  DL_DEST = nil, -- nil: Windows Downloads folder
  UP_SOURCE = nil, -- nil: Windows Downloads folder
  DL_FOLDERS = {}, -- additional folders where dl may ask to save documents
}
```

Local values override the config's defaults. Without this file the defaults
are Windows SSH, WSL's default distribution, no main host, and Downloads for
`dl` and `up`. A missing file gives one toast per start explaining how to
create it. A broken file gives one toast and uses those defaults. Unknown
keys give a warning naming them and any replacement name; valid settings
still apply. Editing the local file reloads the config; after creating it for the first time,
use “Reload configuration” in the command palette or restart WezTerm.
To keep the defaults without a startup toast, create
`%USERPROFILE%\.wezterm.local.lua` containing `return {}`. The missing-file
toast is suppressed while a migration question is offered.

`MAIN_HOST` is an alias in the selected SSH client's config. Ctrl+Alt+T opens
a new tab logged in to it; the new-tab menu also has “SSH through WSL (dev)”
or “SSH (dev)”, depending on the route. Tools use it as a fallback when the
tab's host cannot be read. A readable tab keeps its own host. With
`MAIN_HOST = nil`, the menu entry is omitted and the key asks you to set it.
Ctrl+Shift+Enter continues to toggle fullscreen.
WezTerm takes Ctrl+Alt+T, so Bash's M-C-t (transpose-words) no longer reaches
the shell.

Updates from “Update this WezTerm config from the tab's SSH host” or
`dl --wezterm` install the host's config unchanged and keep the previous
copy as `.wezterm.lua.bak`. If the local settings file is absent, an update
shows the machine's settings and asks before saving them there. An update
from an older config offers this migration on the first reload, reading its
saved `.bak` and showing its modification date. `PASTE_FALLBACK_HOST` becomes
`MAIN_HOST`, or `SSH_LAUNCH_HOST` if the old fallback was unset. `MAIN_HOST`
in the old copy takes precedence. Unreadable fields and a different old
launch host that was skipped are named in the question; readable fields
still migrate.
Declining the migration keeps using the backup's settings until you create
the local file or accept a later update. Existing local files are left intact,
including broken ones; fix those in the local file itself.

For the first move from inline settings, use the palette or `dl --wezterm`
update so the old copy is saved. Before a hand copy, rename the old config
to `%USERPROFILE%\.wezterm.lua.bak`, or write `.wezterm.local.lua` first.
Copying over the old file cannot recover its settings; the missing-file toast
explains the steps. Check the backup's date and values before accepting
migration, since it may come from an earlier update. A new-format backup is
not offered for migration.

`windows` runs Windows' ssh and scp; tool logins need a key. Choose `wsl`
on a laptop where you type a password for the tab: every tool then uses
Ubuntu's shared SSH connection. The setting applies to every host on this
machine. Windows paths go through the selected distribution's `wslpath`,
including custom automount roots. Use full Windows paths for `DL_DEST` and
`UP_SOURCE`.

Set up a password-login laptop:

1. In PowerShell, check `wsl.exe --list --verbose`. Use an Ubuntu WSL2
   distribution and put `SSH_WSL_DISTRO = 'Ubuntu'` in `.wezterm.local.lua`
   if it is not the default.
2. In that distribution, install dotfiles with `./setup.sh --bash`. It links
   `~/.ssh/config.d/20-wsl.conf`: sharing with a socket in WSL's filesystem,
   five minutes of persistence after the last SSH client ends, 15-second
   keepalives with three missed replies, quiet logging, and
   `SendEnv LC_TAFK_WEZTERM`. Machine-local overrides take precedence.
3. Put the host alias in WSL's untracked `~/.ssh/config.local`. WSL has its
   own SSH config and known-hosts file:

   ```sshconfig
   Host dev
       HostName myhost
       User you
   ```

   Update dotfiles on the SSH host too: `forwards --help` must list
   `hold --shared` before using the WSL route.

4. Copy `configs/wezterm.lua` unchanged to `%USERPROFILE%\.wezterm.lua`.
   Create `%USERPROFILE%\.wezterm.local.lua` using the table above with
   `SSH_ROUTE = 'wsl'` and `MAIN_HOST = 'dev'`. WezTerm appends its revision
   variable to `WSLENV`, preserving existing entries, so `dotfiles verify`
   on the host can check the copy.
5. Remove any interim `LocalForward` for these tool ports from the Windows
   and WSL SSH configs, including `config.local`. Close the old connections
   that still hold those ports, then open a new tab with `wsl ssh dev`
   (or `wsl -d Ubuntu ssh dev`) in PowerShell, or press Ctrl+Alt+T to open
   the `MAIN_HOST` tab. The same alias appears in the launch menu.
6. Type the password once, then press Ctrl+Alt+P. The forwards listen in WSL
   on `127.0.0.1`, and WezTerm checks them from Windows before reporting
   success. WSL2's default localhost forwarding should make them available
   to the Windows browser. If that check fails, confirm WSL's
   `localhostForwarding=true` setting; on supported Windows versions,
   `networkingMode=mirrored` in `%USERPROFILE%\.wslconfig` is another option.
   Restart WSL after changing its networking settings.

Start tabs as `wsl [-d Ubuntu] ssh dev`, using an alias whose connection
options live in WSL's SSH config. Shared tools refuse SSH options with arguments
(such as `-l`, `-p`, `-J`, `-F`, `-o`, and `-S`) and WSL's `--user`, because
those can select a different connection or socket owner. The toast says
“start the tab as ssh ALIAS”; a fallback host does not bypass that check.
Flags such as `-tA` are supported. WezTerm may report such a tab's process
as `wslhost.exe`; the tools then read the command line from the `wsl.exe`
that started it.

The tab and tools must use the same distribution. If the tab's `-d` differs
from `SSH_WSL_DISTRO`, tools give a distribution-mismatch toast. An omitted
distribution means WSL's current default; set the option and setting alike.
If WSL cannot start, its error is shown in the toast.

Ctrl+Alt+P, downloads, uploads, image paste, and config updates use the live
master only. With no connection they give one toast,
“dev: not connected; reconnect the tab”. After sleep or network loss, open
the tab's SSH connection again to log in. A stopped forwarded tool produces
no output in the tab. `forwards close` on the host also ends the shared hold;
its client supervisor cancels those forwards without ending the tab.

Open forwards close a minute after the host's last tab closes, as
Ctrl+Alt+P's close does, with at most one toast. While forwards are open,
WezTerm checks about once a second whether a tab on that host is still open:
one started as `ssh you@dev` or with options counts too. A tab you switch
away from and a second tab on the host keep them, and so does a tab whose
ssh is back within the minute after a reconnect. Other hosts' forwards are
untouched. WezTerm has no event for a closed tab and runs nothing once it
exits, so in this route the hold's supervisor in WSL also ends the hold, and
cancels its forwards, once no interactive `ssh` to the host has run in WSL
for a minute. Closing WezTerm itself therefore closes them within about a
minute, and so does leaving a tab at PowerShell for that long. scp's
transfers and `ssh -O` commands don't count as interactive; another ssh
command to the host, such as git's, does while it runs. Each opening's hold
has an id, and these closes end only the hold they opened, so a late close
leaves a newer opening's hold and forwards alone.

Closing the last tab then starts the five-minute idle timer, as it does
without forwards, once no other SSH clients remain. WSL2 may stop an idle
distribution sooner, ending the master before five minutes; brief tab
reopening may therefore ask for a password.

In the Windows route, the forwards close with the last tab only while
WezTerm runs: its tunnel is a separate connection that outlives WezTerm.
After closing WezTerm itself, close them with `forwards close` on the host
or Ctrl+Alt+P in a new tab on that host. The close logs in with your key
like the other tools; if that fails (the agent is locked, say), the toast
says so and nothing retries: Ctrl+Alt+P in a tab on the host closes them.

Two rare cases can still leave forwards closed that you just opened, or
listed as open after they closed: in the Windows route, a host that answers
but whose login takes longer than about seven minutes to start a command
(an open or a close then outlives the time WezTerm waits for it), and a
close crossing a new opening at the very moment both reach the host.
Ctrl+Alt+P brings them back in step: if it reports them closed, press it
again to open them.

To return to Windows SSH, set `SSH_ROUTE = 'windows'` in `.wezterm.local.lua`.
The previous config copy from an update remains beside it as `.wezterm.lua.bak`.

## AI command drafting (Alt+I)

For the commands you don't remember and the ones you would otherwise assemble
from man pages, `shell/tools/ai-command.sh` drafts a command from a plain
request at the prompt, in Bash and Zsh. `bin/ai-command` asks Claude.

1. Type the request where the command would go and press `Alt+I`.
   `find every JSON file changed in the last week` becomes
   `find . -type f -name '*.json' -mtime -7`, with the cursor at the end.
2. Read it, edit it if you like, and press Enter to run it. A drafted command
   is only text in the command line: it never runs, and is never evaluated,
   until you press Enter. A multiline command, such as a loop, arrives whole.
3. To change it, press `Alt+I` again and answer `refine>` with a correction,
   such as `use absolute paths and exclude node_modules`. The correction and
   the command line as it now reads, your edits included, go to the same
   conversation, and the answer replaces the command line again.

Zsh shows `refine>` under the command line. Bash shows the command dimmed with
`refine>` under it, and erases both once you answer. Ctrl+C or an empty answer
at `refine>`, and Ctrl+C while Claude is working, leave the command line as it
was; so does a failure, which prints one line saying why. A correction that
fails, or that you interrupt while Claude is working, is not resumed: the next
`Alt+I` asks for the correction again and starts a new conversation from the
command line.

A conversation ends at the next prompt (you ran the command, or pressed Ctrl+C
on the line), when you change directory, and with `Alt+Shift+I`. The next
`Alt+I` then takes the command line as a new request. Every shell, and so every
tmux pane, has its own conversation. Inside and outside tmux the keys are the
same: neither tmux nor the tracked WezTerm configuration binds `Alt+I` or
`Alt+Shift+I`.

`bin/ai-command` reads these at each request; export them, for example from
`~/.shell.local`:

| Variable | Default | Meaning |
|---|---|---|
| `AI_COMMAND_BACKEND` | `claude` | The AI CLI; Claude is the only backend so far |
| `AI_COMMAND_MODEL` | `haiku` | Model alias or name; empty uses Claude's configured model |
| `AI_COMMAND_EFFORT` | `low` | Reasoning effort; empty uses Claude's configured effort |
| `AI_COMMAND_TIMEOUT` | `60` | Seconds to wait for an answer |

`CLAUDE_FLAGS` does not apply: it can enable tools, skip permission checks, or
load plugins, none of which belong in this helper.

What runs, and what is sent:

- `claude -p`, with your existing login, `--safe-mode` (no CLAUDE.md, plugins,
  hooks, MCP servers, skills, or custom commands and agents), `--tools ""` (no
  tools, so it cannot run, read, or write anything), `--setting-sources user`,
  `--strict-mcp-config`, `--permission-mode dontAsk`, its own
  `--system-prompt`, and structured output (`--output-format json
  --json-schema`). `--bare` would isolate it further, but it accepts only
  `ANTHROPIC_API_KEY`, never a claude.ai login. User settings still load, so
  their `env` (telemetry switches) and any `apiKeyHelper` apply.
- The request carries your shell and its version, the OS release and
  architecture, the working directory, and the request or correction; a
  correction also carries the command line. Not your history, environment, or
  files. Claude Code adds its own summary of its process (working directory,
  `$SHELL`, kernel version) and account context, as it does for any session.
  The text goes over stdin, so it never shows in the process list.
- An empty answer, one with control characters, or anything that isn't a
  single command string is rejected, and the command line is left alone.
- Each conversation is a Claude session with a fresh UUID: created with
  `--session-id`, continued with `--resume` and that UUID, never `--continue`.
  Claude runs from `~/.cache/dotfiles/ai-command`, so these sessions are filed
  apart from your projects': `claude --continue` in a project never picks one
  up. Claude Code removes them with its other transcripts (`cleanupPeriodDays`,
  30 days by default).

To move or turn off the keys, rebind in `~/.shell.local`. The bindings are in
the emacs keymap; vi-mode users bind the same widgets in vi insert mode
(`bindkey -M viins`, `bind -m vi-insert -x`).

```bash
if [[ -n "${ZSH_VERSION:-}" ]]; then
    bindkey -M emacs -r '^[i' '^[I'                  # off
    bindkey -M emacs '^Xa' ai-command                # Ctrl+X a drafts or corrects
    bindkey -M emacs '^XA' ai-command-reset          # Ctrl+X A starts over
else
    bind -r '\ei'; bind -r '\eI'                     # off
    bind -x '"\C-xa": _ai_command_widget'            # Ctrl+X a drafts or corrects
    bind -x '"\C-xA": _ai_command_reset_widget'      # Ctrl+X A starts over
fi
```

## Agent list (agents)

`bin/agents` lists the coding agents (Claude Code, Codex, OpenCode, pi) in
every tmux session, the ones that need you first, and takes you to one:

```bash
agents          # the list, from a shell in tmux or outside it
agents next     # to the next agent that needs you; again for the one after
agents pick     # the list, then to the agent whose key you press
```

```text
  STATE    AGENT   WHERE     REPOSITORY  BRANCH     LAST  TITLE
◆ needs    claude  api:2.1   api         main       4m    Fix the flaky login test
● done     codex   main:1.5  dotfiles    main       12m   Trim the startup path
✻ idle     claude  main:1.2  dotfiles    fix/theme  1h    Vesper's border color
✻ working  claude  api:1.1   api         feat/auth  now   Add token refresh
```

The rows are in the order of whose turn it is, yours at the top. `WHERE` is
session:window.pane, so agents in one window differ by the last number, which
`<prefix> q` shows on the panes; `*` marks the pane you are in. `LAST` is the
time since the agent finished, asked, or began its turn (Codex: used a tool),
and `TITLE` the title it gave its pane. `agents --help` explains each state.

`agents next` goes to the pane of the agent that has waited longest for an
answer, then of the one that finished first, in any session. One you leave
unanswered comes round again after the others. When none is left it goes
through the agents at rest in the window you are in, the last to finish first.
That is for several agents in one window: the badge takes a finished agent as
seen once you focus any pane of its window, so there `idle` can be a turn that
has just ended. It never goes to an agent that is working, and says so when
there is nobody to go to.

The states are the [agent badge](../plugins/shared/README.md)'s. OpenCode and
pi have no badge, so they are listed without a state and `next` passes them
by; with the badge feature off, so is every agent.

No key is bound. For the list in a popup on Ctrl+A then A, and the jump on
Alt+Q, add either line to `~/.tmux.local.conf` and press `<prefix> r`:

```bash
bind a display-popup -E -w 90% -h 50% '"$DOTFILES_DIR/bin/agents" pick'
bind -n M-q run-shell '"$DOTFILES_DIR/bin/agents" next'
```

Neither key does anything in tmux, or in the programs `keymap` covers; in Zsh,
Alt+Q is `push-line`, which the second line takes. In the popup, press the key
at the left of a row to go there, Enter for the first row, or `q` or Esc to
close it.

There is nothing else to turn off: `agents` runs only when you call it, and no
shell or tmux server loads anything for it. To take a key back, delete its
line and press `<prefix> r`; for Alt+Q, also run `tmux unbind -n M-q`, since a
reload leaves it bound. `next` keeps where it has been in two options on the
agents' panes, `@agents_went` and `@agents_due`, which go with the pane.

## Folder trust (agent-trust)

Claude Code and Codex each ask before working in a folder you haven't
trusted. `bin/agent-trust` answers for both from your own terminal:

```bash
agent-trust ~/src/project           # trust it in Claude Code and Codex
agent-trust --codex ~/src/project   # one agent only (or --claude)
agent-trust --revoke ~/src/project  # each agent asks again
agent-trust --list                  # trusted folders; (gone) marks missing ones
agent-trust --prune                 # remove the entries of folders that are gone
agent-trust --dry-run ...           # show the change, write nothing
```

It shows the change, asks on the terminal, writes each file atomically, and
reads it back. A path resolves without symlinks, and a folder inside a linked
git worktree stands for its main repository, which both agents consult for
every worktree of it.

- **Claude Code:** `hasTrustDialogAccepted` in the folder's entry of
  `~/.claude.json` (`$CLAUDE_CONFIG_DIR/.claude.json` when set), written under
  the lock Claude takes for that file, so running sessions keep the change. A
  new entry gets Claude's default project fields; revoking clears the flag and
  keeps the entry. Inside a git repository Claude counts the folders from the
  working directory up to the repository root; outside one, a trusted folder
  covers its subfolders.
- **Codex:** `trust_level = "trusted"` in `[projects."PATH"]` of
  `~/.codex/config.toml` (`$CODEX_HOME`), edited as text so the rest of the
  file keeps its formatting and comments; the result is parsed and compared
  before it is written. Revoking removes the key, and the table when nothing
  else is in it. `bin/ai-config` never touches these tables.

It refuses your home folder (Claude never keeps its trust), its parents, `/`
and `/tmp`. It also refuses to run in an agent's command shell (`CLAUDECODE`,
`AI_AGENT`, `CODEX_THREAD_ID`, `CODEX_SANDBOX`, `OPENCODE` and similar are
set there) and, to change anything, without a terminal to ask on. The Claude
defaults also deny `Bash(agent-trust*)`.

## Adding a theme

See [adding a theme](theme-system.md#adding-a-theme).

## Checking changes

```bash
bash -n path/to/script.sh
./setup.sh --dry-run --bash
./bin/dotfiles verify -v
```

For the full suite and its isolation rules, see [testing](testing.md). Develop
in a separate checkout, not the live one (see [maintenance](maintenance.md)).

## Conventions

- `setup.sh` orchestrates. Put logic in `lib/`, `installers/`, or `shell/`.
- Set `EDITOR` only in `shell/env.sh`; `dotfiles verify` checks this.
- Keep install libraries out of shell startup.
- Pin tool versions and bump them explicitly.
