#!/bin/bash
set -euo pipefail

TEST_REPO_ROOT="${TEST_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
TEST_ROOT="${TEST_ROOT:-$(mktemp -d)}"
TEST_SYSTEM_PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

fixture_init() {
    mkdir -p "$TEST_ROOT/home" "$TEST_ROOT/config" "$TEST_ROOT/data" \
        "$TEST_ROOT/state" "$TEST_ROOT/cache" "$TEST_ROOT/tmp" "$TEST_ROOT/bin" \
        "$TEST_ROOT/tmux"
    export HOME="$TEST_ROOT/home"
    export XDG_CONFIG_HOME="$TEST_ROOT/config"
    export XDG_DATA_HOME="$TEST_ROOT/data"
    export XDG_STATE_HOME="$TEST_ROOT/state"
    export XDG_CACHE_HOME="$TEST_ROOT/cache"
    export TMPDIR="$TEST_ROOT/tmp"
    export TMUX_TMPDIR="$TEST_ROOT/tmux"
    # The host's release must not decide what a test sees (GitHub's runner is
    # newer than the fixtures); a test that needs another writes its own.
    printf 'ID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n' > "$TEST_ROOT/os-release"
    export DOTFILES_OS_RELEASE="${DOTFILES_OS_RELEASE:-$TEST_ROOT/os-release}"
    # Shells record when they loaded under the runtime directory.
    mkdir -p "$TEST_ROOT/run"
    export XDG_RUNTIME_DIR="$TEST_ROOT/run"
    export TMUX=""
    export DOTFILES_DIR="$TEST_REPO_ROOT"
    export DOTFILES_BACKUP_PREFIX="$TEST_ROOT/backups"
    export DOTFILES_SETUP_LOG=0
    # Toolchain homes and selections from the caller would point outside HOME.
    unset NVM_DIR NVM_BIN NVM_INC CARGO_HOME RUSTUP_HOME RUSTUP_TOOLCHAIN ELAN_HOME ELAN_TOOLCHAIN DOTFILES_CALLER_PATH DOTFILES_CALLER_PATH_OWNER
}

# For a test whose result depends on what the machine has, as `dotfiles verify`
# does: drop what the caller's session hands down (a terminal's revision over
# SSH, the operator's DOTFILES_* settings, their XDG directories). Call it before
# fixture_init, which sets its own XDG and DOTFILES_ variables.
fixture_clean_environment() {
    local name
    unset SSH_CONNECTION SSH_CLIENT SSH_TTY
    for name in $(compgen -v LC_TAFK_) $(compgen -v DOTFILES_) $(compgen -v XDG_); do
        unset "$name"
    done
}

# A system PATH without the tools dotfiles manages: the directories of
# TEST_SYSTEM_PATH as links in one directory, less every registered
# component's command (lib/registry.sh). A test on it sees what a machine
# without them sees, whatever the developer has installed (an rg in /usr/bin).
fixture_system_path() {
    local dir="$TEST_ROOT/system-bin" directory entry name
    local -A hidden=() linked=()
    while IFS= read -r name; do
        [[ -z "$name" ]] || hidden[$name]=1
    done < <(bash -c 'source "$1/lib/registry.sh" && printf "%s\n" "${TOOL_BINARY[@]}"' _ "$TEST_REPO_ROOT")
    (( ${#hidden[@]} > 0 )) || { echo "fixture_system_path: no components in the registry" >&2; return 1; }
    mkdir -p "$dir"
    local IFS=:
    for directory in $TEST_SYSTEM_PATH; do
        for entry in "$directory"/*; do
            name="${entry##*/}"
            [[ -x "$entry" && ! -d "$entry" && -z "${hidden[$name]:-}" && -z "${linked[$name]:-}" ]] || continue
            ln -s "$entry" "$dir/$name"
            linked[$name]=1
        done
    done
    printf '%s\n' "$dir"
}

fixture_cleanup() {
    if [[ -n "${TEST_ROOT:-}" && "$TEST_ROOT" == /tmp/* ]]; then
        /bin/rm -rf -- "$TEST_ROOT"
    fi
}

# The operation lock (lib/operation.sh) records each run's id: bookkeeping that
# changes on every run, not managed state, so manifests leave it out.
fixture_manifest() {
    local root="$1"
    find "$root" -path "$root/.git" -prune -o -path '*/dotfiles/operation.lock' -prune -o -printf '%P\t%y\t%m\t%s\t%T@' \
        -exec sh -c 'for f do if [ -f "$f" ]; then sha256sum "$f" | cut -d" " -f1; else printf "%s\n" -; fi; done' sh {} + \
        | LC_ALL=C sort
}

fixture_snapshot() {
    fixture_manifest "$1" | sha256sum | awk '{print $1}'
}

fixture_managed_manifest() {
    local label root
    for label in HOME CONFIG DATA STATE CACHE; do
        case "$label" in
            HOME) root="$HOME" ;;
            CONFIG) root="$XDG_CONFIG_HOME" ;;
            DATA) root="$XDG_DATA_HOME" ;;
            STATE) root="$XDG_STATE_HOME" ;;
            CACHE) root="$XDG_CACHE_HOME" ;;
        esac
        printf '## %s\n' "$label"
        fixture_manifest "$root"
    done
    if [[ -e "$DOTFILES_BACKUP_PREFIX" ]]; then
        printf '## BACKUPS\n'
        fixture_manifest "$DOTFILES_BACKUP_PREFIX"
    fi
}

fixture_managed_snapshot() {
    {
        fixture_snapshot "$HOME"
        fixture_snapshot "$XDG_CONFIG_HOME"
        fixture_snapshot "$XDG_DATA_HOME"
        fixture_snapshot "$XDG_STATE_HOME"
        fixture_snapshot "$XDG_CACHE_HOME"
        [[ ! -e "$DOTFILES_BACKUP_PREFIX" ]] || fixture_snapshot "$DOTFILES_BACKUP_PREFIX"
    } | sha256sum | awk '{print $1}'
}

install_mutation_spies() {
    local command
    export DOTFILES_MUTATION_LOG="$TEST_ROOT/mutations.log"
    : > "$DOTFILES_MUTATION_LOG"
    for command in mkdir mv rm ln cp chmod install apt apt-get dpkg tee systemctl sudo; do
        printf '#!/bin/sh\nprintf "%%s\\t%%s\\n" "%s" "$*" >> "$DOTFILES_MUTATION_LOG"\nexit 97\n' "$command" \
            > "$TEST_ROOT/bin/$command"
        /bin/chmod +x "$TEST_ROOT/bin/$command"
    done
    # A version probe removes its own scratch directory (lib/observe.sh).
    printf '#!/bin/sh\ncase "$*" in "-rf -- /tmp/dotfiles-probe."*) exec /bin/rm "$@" ;; esac\nprintf "rm\\t%%s\\n" "$*" >> "$DOTFILES_MUTATION_LOG"\nexit 97\n' \
        > "$TEST_ROOT/bin/rm"
    # Unit state queries are reads: report an inactive, disabled unit.
    printf '#!/bin/sh\ncase "$1" in is-active) exit 3 ;; is-enabled) echo disabled; exit 1 ;; esac\nprintf "systemctl\\t%%s\\n" "$*" >> "$DOTFILES_MUTATION_LOG"\nexit 97\n' \
        > "$TEST_ROOT/bin/systemctl"
    export PATH="$TEST_ROOT/bin:$TEST_SYSTEM_PATH"
}

# fake_command PATH true|false|echo: a tiny executable standing in for a
# binary. Not a copy of /usr/bin/true: where coreutils is one multicall binary
# (Ubuntu 26.04's uutils), a copy under another name is not true.
fake_command() {
    case "$2" in
        true) printf '#!/bin/sh\nexit 0\n' ;;
        false) printf '#!/bin/sh\nexit 1\n' ;;
        echo) printf '#!/bin/sh\necho "$@"\n' ;;
        *) return 2 ;;
    esac > "$1"
    /bin/chmod +x "$1"
}

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "expected '$2', got '$1'${3:+ ($3)}"; }
