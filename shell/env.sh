#!/bin/bash
# Static exports and PATH composition: the single source of truth for PATH.
# Sourced before shell/env-runtime.sh by entry/profile.sh and shell/init.sh.
#
# Owned variables (EDITOR, PROJECTS_DIRS, RIPGREP_CONFIG_PATH here; PAGER and
# LESS in entry/profile.sh) resolve in layers, each overriding the one before:
# the repo defaults below, assigned regardless of inherited values; then
# ~/.shell.env and ~/.shell.env.d/*.sh, sourced at the end of this file;
# then direnv, which shell/env-runtime.sh applies afterwards.
#
# The exported fingerprint lets child shells reuse an unchanged environment.
# Changed inputs refresh even under a long-lived parent. `reload` clears the
# fingerprint to force recomputation. CWD-sensitive exports live in
# shell/env-runtime.sh; interactive tool init lives in shell/tool-init.sh.

source "$DOTFILES_DIR/shell/env-fingerprint.sh"
_dotfiles_env_fingerprint
unset -f _dotfiles_env_fingerprint
unset _DOTFILES_ENV_LOADED
if [[ "$_dotfiles_env_racy" == 0 && -n "$_dotfiles_env_current" && "${_DOTFILES_ENV_FINGERPRINT:-}" == "$_dotfiles_env_current" ]]; then
    # A read-only cache still permits reuse of an equal stat-derived fingerprint.
    if [[ "$_dotfiles_env_cache_hit" == 0 ]]; then
        source "$DOTFILES_DIR/shell/env-cache.sh"
        _dotfiles_env_store
        unset -f _dotfiles_env_store _dotfiles_env_capture
    fi
    unset _dotfiles_env_current _dotfiles_env_cache_hit _dotfiles_env_racy \
        _dotfiles_env_input_names _dotfiles_env_files _dotfiles_env_metadata _dotfiles_env_dates _dotfiles_env_targets
    return 0
fi

# direnv owns the active project's diff. Rebuilding under it would overwrite
# project exports without making direnv reapply them, or corrupt its old base.
# Defer until env-runtime.sh unloads that scope; do not unwind its diff here.
if [[ -n "${DIRENV_DIFF:-}${DIRENV_WATCHES:-}" ]]; then
    _dotfiles_env_deferred=1
    unset _dotfiles_env_current _dotfiles_env_cache_hit _dotfiles_env_input_names \
        _dotfiles_env_files _dotfiles_env_metadata _dotfiles_env_dates _dotfiles_env_targets _dotfiles_env_racy
    return 0
fi

_dotfiles_env_inherited_path="${PATH:-}"
_dotfiles_env_previous_path="${_DOTFILES_ENV_PATH:-}"
if [[ -z "${_DOTFILES_BASE_PATH+x}" ]]; then
    export _DOTFILES_BASE_PATH="${PATH:-}"
fi
PATH="$_DOTFILES_BASE_PATH"

# ==============================================================================
# PATH Composition
# ==============================================================================

# opencode's self-update reruns its installer, which appends a PATH line to
# ~/.bashrc (a repo symlink) unless this directory is already on PATH. The
# ~/.local/bin launcher still resolves first.
[[ -d "$HOME/.opencode/bin" ]] && PATH="$HOME/.opencode/bin:$PATH"

# User directories
[[ -d "$HOME/bin" ]] && PATH="$HOME/bin:$PATH"
[[ -d "$HOME/.local/bin" ]] && PATH="$HOME/.local/bin:$PATH"
[[ -d "/usr/local/bin" ]] && PATH="/usr/local/bin:$PATH"

# Dotfiles user commands
[[ -d "${DOTFILES_DIR:-}/bin" ]] && PATH="$DOTFILES_DIR/bin:$PATH"

# NVM (stable symlink to active version — no nvm.sh sourcing needed)
export NVM_DIR="$HOME/.nvm"
[[ -d "$NVM_DIR/default/bin" ]] && PATH="$NVM_DIR/default/bin:$PATH"

# Go
if [[ -d "$HOME/go" ]]; then
    export GOPATH="$HOME/go"
    [[ -d "$GOPATH/bin" ]] && PATH="$GOPATH/bin:$PATH"
fi

# Rust
if [[ -d "$HOME/.cargo" ]]; then
    export CARGO_HOME="$HOME/.cargo"
    [[ -d "$CARGO_HOME/bin" ]] && PATH="$CARGO_HOME/bin:$PATH"
fi

# Lean: elan proxies select each project's lean-toolchain.
[[ -d "$HOME/.elan/bin" ]] && PATH="$HOME/.elan/bin:$PATH"

# ==============================================================================
# Tool-Specific Settings
# ==============================================================================

# Editor
EDITOR="vi"
for _dotfiles_editor in nvim vim nano; do
    if command -v "$_dotfiles_editor" >/dev/null 2>&1; then
        EDITOR="$_dotfiles_editor"
        break
    fi
done
unset _dotfiles_editor
export EDITOR
# The agents' external-editor keys (Claude's Ctrl+G, Codex's Ctrl+E, OpenCode's
# Ctrl+X E) open $VISUAL. compose-editor joins their prompt box to the tmux
# compose pane and runs $EDITOR for everything else. A VISUAL of your own wins.
if [[ -z "${VISUAL:-}" || "$VISUAL" == "$EDITOR" || "${VISUAL##*/}" == compose-editor ]] \
    && [[ -x "${DOTFILES_DIR:-}/bin/compose-editor" ]]; then
    export VISUAL="$DOTFILES_DIR/bin/compose-editor"
else
    export VISUAL="${VISUAL:-$EDITOR}"
fi

# Python
export PYTHONDONTWRITEBYTECODE=1
export PIP_REQUIRE_VIRTUALENV=false
export RIPGREP_CONFIG_PATH="$HOME/.ripgreprc"

# Telemetry off for everything started from here: Pi's install and update
# pings (whatever ~/.pi/agent/settings.json says), and gh's usage events (a
# device id, command, flag names, and any AI agent running it; see
# `gh help telemetry`), and ONNX Runtime's usage telemetry (on import it opens
# a usage store under ~/.cache/Microsoft and, during inference, an outbound
# connection).
export PI_TELEMETRY=0
export GH_TELEMETRY=false
export ORT_DISABLE_TELEMETRY=1
# Antigravity's agy checks for and installs updates at every start; dotfiles
# upgrade antigravity owns its updates (an explicit `agy update` ignores this,
# so shell/tools/antigravity.sh refuses it).
export AGY_CLI_DISABLE_AUTO_UPDATE=true

# Node.js
# NODE_OPTIONS is deliberately not set: every node process would inherit it,
# including small CLIs. Set it per project in .envrc if a tool needs it.

# Docker
export DOCKER_BUILDKIT=1
export COMPOSE_DOCKER_CLI_BUILD=1

# Theme-specific variables are deliberately absent from Layer 0. Interactive
# startup adds them only when the optional theme feature is enabled.

# Project search roots for proj, fzf-project, and cproj (colon-separated).
export PROJECTS_DIRS="$HOME/projects:$HOME/work:$HOME/dev:$HOME/code:$HOME/src"

# ==============================================================================
# WSL-Specific Environment
# ==============================================================================

if [[ "${DOTFILES_WSL:-0}" == "1" ]] || command -v wslpath >/dev/null 2>&1; then
    # DISPLAY: don't override if already set (WSLg sets this automatically)
    if [[ -z "${DISPLAY:-}" ]]; then
        if [[ -f /etc/resolv.conf ]] && grep -q "nameserver.*172\." /etc/resolv.conf 2>/dev/null; then
            DISPLAY="$(awk '/nameserver/{print $2; exit}' /etc/resolv.conf):0"
            export DISPLAY
        else
            export DISPLAY=:0
        fi
    fi
    export LIBGL_ALWAYS_INDIRECT=1
    export BROWSER="wslview"
    export WSLENV="USERPROFILE/pu:APPDATA/pu"

    # Strip Windows PATH entries that shadow Linux tools
    if [[ -n "$PATH" ]]; then
        PATH=$(echo "$PATH" | tr ':' '\n' | grep -v -E \
            '/mnt/c/Windows/(System32/(Wbem|WindowsPowerShell|OpenSSH)|SysWOW64)' | \
            tr '\n' ':' | sed 's/:$//')
        export PATH
    fi

    # WIN_USER is recorded as data-only machine state at install time.
    if [[ -z "${WIN_USER:-}" ]]; then
        _dotfiles_preferences="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/preferences.tsv"
        if [[ -r "$_dotfiles_preferences" ]]; then
            WIN_USER="$(awk -F '\t' '$1 == "machine.win_user" { print $2; exit }' "$_dotfiles_preferences")"
            [[ -z "$WIN_USER" ]] || export WIN_USER
        fi
        unset _dotfiles_preferences
        if [[ -z "${WIN_USER:-}" ]]; then
            [[ -z "${_WIN_USER_WARNED:-}" ]] && echo "Warning: WIN_USER not set — run setup.sh to configure WSL environment." >&2
            _WIN_USER_WARNED=1
        fi
    fi

    # Windows paths (derived from WIN_USER)
    if [[ -n "${WIN_USER:-}" ]]; then
        export WIN_HOME="/mnt/c/Users/$WIN_USER"
        export WIN_DESKTOP="$WIN_HOME/Desktop"
        export WIN_DOWNLOADS="$WIN_HOME/Downloads"
        export WIN_DOCUMENTS="$WIN_HOME/Documents"
        export WIN_SSH="$WIN_HOME/.ssh"
    fi
fi

# ==============================================================================
# Machine settings
# ==============================================================================

# ~/.shell.env and its numbered fragments override the defaults above for every
# shell that reads Layer 0, agents' non-interactive shells included. Environment
# only (exports, PATH); no aliases, functions, output or prompts. Interactive
# settings belong in ~/.shell.local.
if [[ -r "$HOME/.shell.env" ]]; then
    source "$HOME/.shell.env"
fi

# Keep sourcing at the caller's scope, as with ~/.shell.env. Glob order is
# filename order; an absent or empty directory is fine in both Bash and Zsh.
_dotfiles_env_nomatch=0
_dotfiles_env_failglob=0 _dotfiles_env_nullglob=0
if [[ -n "${ZSH_VERSION:-}" ]] && [[ -o nomatch ]]; then
    _dotfiles_env_nomatch=1
    unsetopt nomatch
fi
if [[ -n "${BASH_VERSION:-}" ]]; then
    if shopt -q failglob; then _dotfiles_env_failglob=1; fi
    if shopt -q nullglob; then _dotfiles_env_nullglob=1; fi
    shopt -u failglob nullglob
fi
_dotfiles_env_fragments=("$HOME"/.shell.env.d/*.sh)
if (( _dotfiles_env_nomatch )); then setopt nomatch; fi
if (( _dotfiles_env_failglob )); then shopt -s failglob; fi
if (( _dotfiles_env_nullglob )); then shopt -s nullglob; fi
for _dotfiles_env_fragment in "${_dotfiles_env_fragments[@]}"; do
    [[ ! -f "$_dotfiles_env_fragment" || ! -r "$_dotfiles_env_fragment" ]] \
        || source "$_dotfiles_env_fragment"
done
unset _dotfiles_env_fragment _dotfiles_env_fragments _dotfiles_env_nomatch _dotfiles_env_failglob _dotfiles_env_nullglob

source "$DOTFILES_DIR/shell/env-path.sh"
_dotfiles_env_finish_path
unset -f _dotfiles_env_finish_path
if [[ "$_dotfiles_env_cache_hit" == 0 ]]; then
    source "$DOTFILES_DIR/shell/env-cache.sh"
    _dotfiles_env_store
    unset -f _dotfiles_env_store _dotfiles_env_capture
fi
export _DOTFILES_ENV_FINGERPRINT="$_dotfiles_env_current"
unset _dotfiles_env_current _dotfiles_env_cache_hit _dotfiles_env_inherited_path _dotfiles_env_previous_path \
    _dotfiles_env_input_names _dotfiles_env_files _dotfiles_env_metadata _dotfiles_env_dates _dotfiles_env_targets _dotfiles_env_racy
