# Dotfiles

Tiered dotfiles for Ubuntu 22.04/24.04/26.04 and WSL2 (x86_64 and aarch64).
The base tiers need no sudo, so the full shell environment also works on
managed machines where you can't get root.

## Install

On a fresh machine, `bootstrap.sh` installs Git if needed, clones the repo to
`~/dev/dotfiles` (override with `DOTFILES_DIR`), and runs `setup.sh`. It uses
`--bash` unless you pass other flags after `--`:

```bash
curl -fsSL https://raw.githubusercontent.com/tafk7/dotfiles/main/bootstrap.sh | bash
curl -fsSL https://raw.githubusercontent.com/tafk7/dotfiles/main/bootstrap.sh | bash -s -- --full --tail
```

From a checkout, run `./setup.sh` with a tier. With no arguments it prints help
and changes nothing.

| Tier | Adds | Sudo |
|---|---|---|
| `--config` | Links configs for tools that are already installed | No |
| `--bash` | Pinned CLI tools in `~/.local/bin` through eget: starship, eza, bat, fd, ripgrep, fzf, zoxide, delta, btop, gdu, glow, lazygit, gh, uv, sd, direnv | No |
| `--dev` | zsh, build tools, clipboard, Neovim and its pinned plugins, tmux, shellcheck, harper-ls | Yes |
| `--work` | NVM and pinned Node, Docker, rustup and the pinned Rust toolchain, [elan for Lean](docs/lean.md), and Docker Sandboxes (`sbx`) with KVM access where supported | Yes |

Each tier includes the ones before it. If you pass several tiers, the highest
one wins. Every tier runs on each supported platform; `sbx` and its KVM access
need native Ubuntu 24.04/26.04, so `--work` skips them on 22.04 and WSL2.

The following selections combine with any tier:

| Flag | Adds |
|---|---|
| `--ai`, or `--claude` `--codex` `--opencode` | The core AI CLIs: all three, or only the ones you name |
| `--pi` `--omp` `--antigravity` | Optional AI CLIs (Pi, Oh My Pi, Antigravity's `agy`): only their own flags install them, alone or beside `--ai` |
| `--full` | Same as `--work --ai` |
| `--tail` | Tailscale package and service; does not enroll the machine |
| `--rdp` | xrdp server with an XFCE session |
| `--azure` `--gcloud` `--aws` | Cloud CLIs |

`--full` never adds RDP, Tailscale, or cloud CLIs; you always choose those
explicitly. RDP in particular opens a network listener. Leave AI off where your
organization manages those CLIs. The shell helpers work with whatever `claude`, `codex`,
`opencode`, `pi`, `omp`, or `agy` is on `PATH`.

Setup options:

- `--dry-run` shows what would change, from what is installed now, and
  changes nothing; on an up-to-date machine it prints no actions.
- `--only X,Y` installs just those selected components; a need that is not
  installed blocks one instead of being installed, and configs are left alone.
- `--reinstall[=X,Y]` reinstalls components that dotfiles installed (all of
  the selection, or the named ones); `--overwrite-configs` replaces configs that
  differ, keeping backups; `--force` is both. Setup never replaces tools that
  something else installed unless you reinstall them.
- `--no-hooks` skips the repository's pre-commit hook.
- `--no-git` skips `~/.gitconfig`.
- `--no-theme` and `--no-agent-badge` turn those features off, and they stay
  off until you re-enable them with `--theme`, `--agent-badge`, or
  `bin/dotfiles-feature`.

`./setup.sh --help` lists every option.

Each setup run adds its tier and selections to the machine profile
(`~/.local/state/dotfiles/profile`), which records what dotfiles manages on
this machine. Flags only add; a preview never writes it. `dotfiles profile`
shows it and changes it:

```bash
dotfiles profile                  # tier, capabilities, AI CLIs, opt-outs
dotfiles profile --add rdp        # save, show the plan, apply on confirmation
dotfiles profile --add pi         # also manage an optional AI CLI
dotfiles profile --remove pi      # stop managing pi; it stays installed
dotfiles profile --tier dev       # lowering uninstalls nothing
dotfiles profile --propose        # derive one from what is installed
```

Older profiles whose `ai all` included Pi keep an existing dotfiles-owned Pi
managed, unless Pi was excluded. The next profile save records it explicitly
as `all,pi`; missing and external Pi are not added. New profiles keep Pi
optional. `dotfiles profile --remove pi` stops managing it and leaves it
installed.

Every run, including `--dry-run`, writes a log to
`~/.local/state/dotfiles/logs/` (`latest.log` is the newest; the last 30 are
kept). It records the command, the checkout revision, the full output, and the
component ledger changes the run made. Set `DOTFILES_SETUP_LOG=0` to skip it.

After setup:

1. Restart the shell and run `dotfiles verify`.
2. Set your Git identity: `git profile add NAME --default` logs in with gh,
   registers an SSH key for authentication and signing, and writes
   `~/.gitconfig.local`. Setup sets no identity, and commits are refused until
   one is set. A second account (work) is a profile that repositories opt
   into; see [Git profiles](docs/customization.md#git-profiles).

For `--work` host setup (KVM, `sbx login`, Tailscale enrollment, the pinned
sbx and its kit builder), see [docs/work.md](docs/work.md). Generic sbx kits
(Claude and Codex harnesses, an LLM gateway, your portable AI preferences) are
in [kits/](kits/README.md).

## What you get

| Classic | Replacement | Alias |
|---|---|---|
| `ls` | eza | `ll`, `la`, `l`, `tree` |
| `cat` | bat | `view` |
| `find` / `grep` | fd / ripgrep | |
| `cd` | zoxide | `z`, `zi` |
| `diff` | delta | used automatically by Git |
| `top` | btop | `top` |
| `sed` | sd | used by `fr` |
| pip + venv | uv | `uvs`, `uvr`, `uva` |

`cheat` searches every alias, function, and keybinding, and `cheat commands`
lists the `bin/` utilities. Some common ones:

```bash
reload / mkcd <dir> / extract <archive>
proj / cproj              # fzf project picker (cd / VS Code)
fgb / fgl / frg           # fzf branch switcher / commit browser / ripgrep
gs ga gc gd gp gpl        # git status/add/commit/diff/push/pull
lg                        # lazygit
tm <name> / ta <name> / tr   # tmux new / attach / resume most recent
yo <command>              # print output and copy it to the clipboard
```

`proj` and `cproj` search the directories in `PROJECTS_DIRS` (default
`~/projects:~/work:~/dev:~/code:~/src`).

### Terminal and tmux

- **tmux:** `Alt+Copy` enters copy mode and copies the selection, and
  `Alt+Paste` pastes the tmux buffer. Every copy, including nvim yanks and
  shell cuts, also goes to the client clipboard over OSC 52 (up to 64 KiB);
  `<prefix> e` sends the newest buffer again. `<prefix> v` enters copy mode on
  the screen as it is. In copy mode, E/S/D/F move, Shift selects as it does in
  a Windows text box, `h` toggles a selection, Ctrl+E/D jump between a shell's
  prompts, `/` searches upward, and `y` copies. Review (ScrollLock,
  `<prefix> f`, `<prefix> /`, `<prefix> o`: an agent's whole conversation in
  copy mode or nvim) is off; [issues/review-mode.md](issues/review-mode.md)
  says why and how to turn it back on. `<prefix> y` or Shift+Copy copies the
  agent's last reply.
  The wheel and PgUp/PgDn page less (`glow -p`, `md`, bat, Git) and Claude's
  transcript. Shift+PgUp/PgDn scroll three lines everywhere: a shell (in
  copy-mode), and Claude, Codex, and OpenCode, also from their compose pane
  (`@scroll-lines` sets the step).
  In Claude, `Ctrl+C` sends Esc, so it can't stop every background agent;
  `<prefix> Ctrl+C` sends the real key. Ctrl+Backspace/Delete delete a word
  and Alt+Backspace/Delete to the line's start or end there too, as in the
  shell, Codex and nvim.
- **Compose:** `Alt+V` opens Neovim in a pane under an agent (Claude, Codex,
  OpenCode) for writing a prompt, with spell checking and, once `--dev` has
  installed harper-ls, grammar marks. `Ctrl+S` pastes the prompt and submits
  it without interrupting a running turn; `Ctrl+Shift+S` (or `,s`) pastes
  without submitting;
  PgUp/PgDn, Shift+PgUp/PgDn, and Ctrl+Home/End scroll the agent. `Ctrl+L` in insert mode fixes
  the last spelling or grammar mark before the cursor. `Alt+V` again switches
  focus; the draft survives closing the pane.
  In testing ([issues/compose-agent-box.md](issues/compose-agent-box.md)): in
  Claude, Codex, and OpenCode, `Alt+V` and the agent's own editor key (Claude
  and Codex `Ctrl+G`, OpenCode `Ctrl+X E`) move what is in the prompt box into
  the compose pane, and quitting it (`:q`, `:wq`) puts the draft back in the
  box; `:cq` keeps it in the draft instead. `Alt+Shift+V` opens the prompt in
  Neovim in Claude's, Codex's or OpenCode's place (elsewhere, the program's own
  editor: pi's, or the shell's Ctrl+X Ctrl+E). This works for
  agents started from a shell with these dotfiles, where `VISUAL` is
  `bin/compose-editor`.
- **Intent keys** ([issues/intent-keys.md](issues/intent-keys.md)): one key per
  intent in every agent. Shift+Tab is each agent's own mode cycle, and
  Alt+Shift+J, K and L are a dial from most access to least: yolo (bypass
  permissions), auto and edits only, in Claude, Codex and OpenCode. Alt+M
  picks a model, Ctrl+PgUp/PgDn change the effort, Ctrl+Z undoes typing (it
  never suspends; prefix+Ctrl+Z does), Alt+Z goes back a turn, and Break
  (Pause) stops whatever runs. Enter sends, Alt+Enter queues a message for
  after the turn and Alt+Shift+Enter takes it back. On the Defy, thumb keys
  queue a message (Alt+Enter), start a new line (Ctrl+J) and paste a
  screenshot (Ctrl+Alt+V).
  WezTerm's fullscreen is Ctrl+Shift+Enter and its font size Ctrl+Shift+=/-/0.
- **Agents:** `agents` lists every coding agent in every tmux session, the
  ones that need you first, with its state, repository, branch and pane.
  `agents next` goes to the next one that needs you, and `agents pick` to the
  one you choose. No key is bound;
  [docs/customization.md](docs/customization.md#agent-list-agents) has the
  lines for a popup and a jump.
- **Key map:** `keymap open` maps every key across the Defy, Windows,
  WezTerm, tmux and the pane programs: who takes each chord, what it costs to
  press, and where sibling programs disagree. `keymap why CHORD` traces one
  chord, and `keymap check` (run in CI) catches new broken keys. See
  [docs/keybindings.md](docs/keybindings.md).
- **WezTerm:** copy [`configs/wezterm.lua`](configs/wezterm.lua) to
  `%USERPROFILE%\.wezterm.lua`, and add `SendEnv LC_TAFK_WEZTERM` to the Host
  block of your Windows `~/.ssh/config`: the copy then reports its revision
  over SSH, and `dotfiles verify` says when it needs copying again. After the
  first copy, `dl --wezterm` on the host, or the command palette's "Update
  this WezTerm config from the tab's SSH host", replaces it from the host
  (`dl --wezterm` asks first) and keeps the old one as `.bak`.
  Copy the config unchanged each time. Per-machine settings live outside
  dotfiles in `%USERPROFILE%\.wezterm.local.lua`, returning a Lua table.
  Use `return {}` in that file to keep the defaults without a startup toast.
  Set `MAIN_HOST` there to add its SSH launch-menu entry and open its tab
  with Ctrl+Alt+T. It is also the fallback when the current tab's host cannot
  be read. On a password-login laptop, set `SSH_ROUTE = 'wsl'` there too;
  see [laptop setup](docs/customization.md#wezterm-ssh-through-wsl).
  For the first move from inline settings, use the palette or `dl --wezterm`
  update. Before a hand copy, rename the old config to `.wezterm.lua.bak`,
  or create the local settings file first. Migration shows the backup's
  modification date and settings before saving. Later updates leave the
  local file intact.
- **Downloads:** `dl FILE... [WINDIR]` on the host saves files to your Windows
  Downloads folder through WezTerm. A last Windows-shaped argument selects a
  different folder: `dl a.pdf b.csv 'C:\Users\you\Desktop'`. WezTerm asks
  before writing outside both Downloads and your configured `DL_DEST`.
  The other destination
  must be in your laptop's Desktop, Documents, Pictures, Videos or Music,
  including subfolders and OneDrive redirects, or in a folder you list under
  `DL_FOLDERS` in [your local settings](docs/customization.md#wezterm-download-folders).
  Update the laptop's WezTerm config first, then the matching host scripts.
  `dl` and `up` warn when the laptop config differs from the host's and point
  to the palette or `dl --wezterm`. Inside tmux they check its live session
  value, falling back to the pane's value. Config updates use the single-file
  protocol older copies understand. Each multi-file download to another folder
  gets one question for the batch; large saves run in bounded chunks. Batches above three files
  show one saved-count toast; smaller batches report each file. A partial
  failure names the failed file and counts any files left unattempted.
  Opening another transfer or settings question cancels the unanswered one;
  an upload cancellation returns to the host immediately. Plain downloads
  continue while a question waits.
  Outside both Downloads and `DL_DEST`, it refuses dot names, executable/script
  files, `desktop.ini` and PowerShell profile folders. System/startup folders, junctions/symlinks, mount points,
  drive roots and network/device paths are always refused.
  It fetches with scp from the tab's
  SSH host (so plain `ssh <host>` must log in without a prompt, as for
  Ctrl+Alt+V). A relative name not found in the current directory is looked up
  in `DL_PATH` (colon-separated; set it in `~/.shell.env`, e.g.
  `export DL_PATH="$DOTFILES_DIR"`); Tab completes those names too. Outside
  WezTerm, `dl` prints the `scp` command to run from the laptop instead.
  Downloads never overwrite: a taken name becomes `name (1).ext`.
- **Uploads:** `up WINFILE... [DEST]` on the host has WezTerm show and ask
  about each Windows file before sending it: `up 'C:\data\a.csv' sub/`, or
  `up 'C:\data\a.csv' 'D:\data\b.csv'`. A last host-shaped argument is DEST;
  otherwise all files land in the current directory. A directory keeps their
  names; one file can be given a new name. Multiple files need a directory.
  Plain `up` opens the Downloads picker. Bare/relative Windows filenames and
  `~` as Windows home are unsupported; `~` means the host home, so
  `up 'C:\data\a.csv' ~/notes/` sends to your host's notes directory.
  Nothing is overwritten, and a cancellation stops the remaining uploads.
  Network/device paths are refused. Outside WezTerm, `up` prints a PowerShell
  `scp` command to run from the laptop.
  For both commands, Windows shapes are `C:\...`, `C:/...`, `\\server\share\...`,
  `/C:/...`, and `file:///C:/...` (file URLs decode `%20` as a space).
  Put the destination last; `--to` is unsupported.
  Drop files or folders into the configured WezTerm to preserve spaces and
  backslashes as Bash arguments, or single-quote manually pasted paths.
  The config uses global POSIX drop quoting for remote Bash. Every Windows
  path dropped into a local PowerShell or cmd tab is affected: backslashes
  are doubled, and names with `$` or backticks can use adjacent quoted chunks.
  Those shells read this differently; paste or type native paths with their
  own quoting there. File-URL and `/C:/` forms are converted to native paths
  in the printed scp fallback commands.
- **Passwords:** `gen16` prints a random 16-character password with at least
  one digit and one special character.
- **WSL:** adds `pbcopy`/`pbpaste`, `cdwin`, and `open`. To use a Windows SSH
  agent such as Bitwarden or 1Password, run `./bin/ssh-bridge enable`.

### AI CLIs

`bin/ai-config` merges the portable settings from `configs/` (`codex.toml`,
`claude-settings.json`, `opencode.json`, `opencode-cli.json`, and `ai/`) into
each CLI's own configuration. Enforced keys are the same everywhere; the
`.defaults` files are starting values each machine keeps once it changes them.
Settings not listed are left alone. See
[docs/ai-configuration.md](docs/ai-configuration.md).

```bash
./bin/ai-config --dry-run
./bin/ai-config --check --plugins
dotfiles upgrade claude           # explicit update through the official installer
dotfiles upgrade opencode         # opencode only notifies about new releases
```

`bin/agent-trust PATH` trusts a folder in Claude Code and Codex, so neither
asks again there; `--revoke`, `--list` and `--prune` (entries of folders that
are gone) manage the rest. It asks on your terminal and refuses to run in an
agent's shell. See [folder trust](docs/customization.md#folder-trust-agent-trust).

`dotfiles upgrade` updates installed CLIs (claude, codex, opencode, pi, omp, antigravity) and
leaves the machine profile alone; `dotfiles profile --add CLI` is what makes
dotfiles install and manage one. `bin/ai-update` is its older name.

`Alt+I` at a Bash or Zsh prompt, inside tmux or not, turns the request typed
there into a command: `find every JSON file changed in the last week` becomes
`find . -type f -name '*.json' -mtime -7`, to read, edit, and run with Enter;
nothing runs before that. `Alt+I` again asks for a correction (`refine> use
absolute paths and exclude node_modules`) in the same conversation, and
`Alt+Shift+I` starts a new one. It uses your Claude login with tools and
customizations off. See
[AI command drafting](docs/customization.md#ai-command-drafting-alti).

`bin/viz` shows an agent's charts, diagrams and HTML reports in your laptop's
browser, since agents in tmux cannot draw on the client screen. It serves
`~/viz` over a Unix socket that only your account can open. You forward a local
port to that socket with ssh, and pages reload when they or their assets
change. `viz open` prints a page's URL. It also opens other files as tabs in a
connected VS Code Remote-SSH window. Claude's `viz` skill tells it where to
write output and how to render it.

```bash
viz path report.html              # ~/viz/<today>/report/index.html, beside its page.toml
viz open ~/viz/2026-09-28/report/       # prints http://127.0.0.1:PORT/2026-09-28/report/; opens it from WezTerm
viz status                        # server, the ssh forward for this machine, VS Code
forwards status                   # whether WezTerm's Ctrl+Alt+P tunnel carries this machine's ports
viz login                         # single-use link that signs a browser in (run it yourself)
```

From WezTerm on Windows, press **Ctrl+Alt+P** in the host's tab (also in the
command palette). It asks the host which ports its shell tools want
(`forwards`; viz today) and opens one background tunnel with all of them;
press it again to close the tunnel. Closing the last tab on that host closes
it a minute later, while WezTerm runs (see
[docs/customization.md](docs/customization.md#wezterm-ssh-through-wsl)).
The `⇅` at the left of tmux's status bar
is lit while a tunnel carries the ports and dim otherwise; `forwards status`
says the same, and `forwards close` closes them from the host. Then `viz open`
in your terminal opens a page in your browser, signed in, through WezTerm
(`viz open` alone opens the index). Agents' `viz open` only prints the URL.

The tunnel has no console, so nothing prints in your sessions. Copy
`configs/wezterm.lua` to `%USERPROFILE%\.wezterm.lua`, and take any viz
`LocalForward` out of `%USERPROFILE%\.ssh\config`: it would hold the port
first, and the tunnel would exit. The sign-in lasts 30 days, or until
`viz login --reset`. Without WezTerm, use the forward `viz status` prints and
sign in with `viz login`.

Two hosts whose accounts share a uid share a default port, so one tunnel holds
it for both; give one host another `VIZ_PORT` in `~/.shell.env`.

A page drafted with `viz path` carries a `page.toml` manifest, and `viz publish
PAGE --to TARGET` copies it somewhere others can see it; `viz targets` lists
the targets and who sees each. See [docs/viz-targets.md](docs/viz-targets.md).

Where systemd runs a user instance, setup installs `viz.service`, so the server
comes back with your first login after a reboot. Open viz tabs retry less often
while it is unreachable and say so in a corner banner. The unit doesn't see
`VIZ_DIR` from your shell; set it with `systemctl --user edit viz` too if you
change it (and in `viz-collect`, below).

Beside it, `viz-collect.service` runs `viz collect`, which keeps live pages
current: `viz publish --to live` registers a command that rewrites a page at
`~/viz/live/NAME/` every interval, and `viz status` shows each one's last run.

### Themes

One global theme colors tmux and everything running in it: Neovim, fzf, bat,
Starship, delta, btop, and lazygit. Any tmux window can have its own theme. See
[docs/theme-system.md](docs/theme-system.md).

```bash
theme                                   # interactive picker (global)
theme -w vesper                         # theme only the current tmux window
theme -w clear                          # window follows the global theme again
theme --nvim gruvbox                    # Neovim keeps gruvbox (:Theme NAME for one editor)
```

Available themes: Gruvbox Material (four variants), Tokyo Night, Kanagawa
Wave/Dragon, Catppuccin Mocha/Latte, Everforest, Vesper, and GitHub Light.

## Local customization

Machine-specific settings go in these files. None of them are tracked.

- `~/.shell.env`: environment for every shell, agents' included, such as
  `PROJECTS_DIRS` or `EDITOR`.
- `~/.shell.env.d/*.sh`: environment and PATH fragments, loaded in filename
  order after `~/.shell.env`, agents' included.
- `~/.shell.local` and `~/.shell.local.d/*.sh`: aliases, functions, prompt,
  and secrets, for interactive shells only.
- `~/.gitconfig.local`: Git identity and commit signing.
- `~/.tmux.local.conf`: tmux options for this machine.
- `~/.ssh/config.local` and `~/.ssh/config.d/*.conf`: SSH host overrides.

See [docs/customization.md](docs/customization.md) for these files and for
adding tools, configs, and aliases.

## Maintenance

`dotfiles verify` checks the checkout, state, the profile's components,
configs, AI settings, host readiness, Git, and what an agent's shell inherits,
and changes nothing. It prints only
what needs attention (`-v` lists every check) and exits 1 when setup has work
to do, 3 when a check could not be made, 2 when something needs you (Tailscale
enrollment, a group login), and 0 otherwise. `--latest` adds newer upstream
releases of pinned tools. `--tier T` checks a tier's components in place of
the profile's, a capability option (`--tail`, `--rdp`, `--ai`, ...) expects
that capability too, and `--all` also looks at every other component that
applies here. `bin/verify` is the older name for `dotfiles verify -v`, with its
`--tier` and `--all` options mapped; it now exits as `dotfiles verify` does.

`dotfiles apply` brings the machine to the checkout and its profile without
pulling: it installs, moves, or repairs what the profile selects, runs their
configure steps, and deploys configs. `dotfiles update` takes upstream
changes: it fetches and shows them, fast-forwards the install-path checkout,
applies the profile, and verifies. It stops on uncommitted changes, a detached
HEAD, or a branch that has diverged from its upstream.

`dotfiles refresh` brings running processes up to date with the disk: the
tmux server's environment, config, badge, and theme. It lists shells and
programs that started before a change dotfiles made and need a restart
(`reload` a shell). Every apply, and so every update, ends with one refresh.

```bash
dotfiles update                   # pull, apply the profile, refresh, verify
dotfiles refresh                  # tmux up to date; list what needs a restart
dotfiles apply --dry-run          # what applying the profile would change
dotfiles apply --only node        # one component (blocked if nvm is missing)
dotfiles verify                   # this machine against the checkout and profile
dotfiles verify --tier work       # a tier against current reality (also --all)
dotfiles upgrade claude           # update one installed AI CLI; the profile stays
./bin/diff-config                 # drift between tracked configs and $HOME
./bin/check-updates               # every pin vs its newest release, plus advisories
./bin/uninstall-tool --dry-run X  # remove a component that dotfiles installed
ls ~/.local/state/dotfiles/backups/   # configs replaced during setup
```

## Documentation

| Document | Covers |
|---|---|
| [architecture](docs/architecture.md) | Shell layers, installation model, state, ownership |
| [customization](docs/customization.md) | Adding tools, configs, aliases; local overrides; SSH and Git per machine |
| [maintenance](docs/maintenance.md) | Development workflow, updates, ownership, recovery |
| [testing](docs/testing.md) | Test isolation, platform coverage, manual checklists |
| [supply-chain](docs/supply-chain.md) | Download trust and replacement guarantees per component |
| [theme-system](docs/theme-system.md) | Global and window themes, how programs follow them, adding themes |
| [work](docs/work.md) | Work-tier sandbox host, Tailscale, cloud CLIs |
| [ai-configuration](docs/ai-configuration.md), [ai-tools-egress](docs/ai-tools-egress.md), [opencode-secure](docs/opencode-secure.md) | AI CLI configuration and network egress |

This repository does not declare a license. Theme attributions are in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
