#!/bin/bash
# Install the checksum-verified elan-init release pinned by versions.lock.
# Stage commands separately: failed updates cannot damage the working bin/,
# and neither adoption nor updates replace settings or existing toolchains.
set -euo pipefail
INSTALLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$INSTALLER_DIR")}"
export DOTFILES_DIR
source "$DOTFILES_DIR/lib/install.sh"
if [[ "${1:-}" == --observe ]]; then observe_component elan; exit; fi

FORCE=false
[[ "${1:-}" != --force ]] || FORCE=true
target="$HOME/.elan/bin"
pin="$(versions_field elan want)"
version="${pin#v}"
if [[ -x "$target/elan" ]]; then
    owner=""
    IFS=$'\t' read -r _ _ owner _ < <(ledger_line elan 2>/dev/null || true) || true
    if [[ "$FORCE" != true && "$owner" != dotfiles ]]; then
        log "Preserving an elan dotfiles does not own; --force adopts its commands and keeps settings and toolchains"
        exit 2
    fi
    current="$("$target/elan" --version 2>/dev/null | version_token || true)"
    if [[ -n "$current" && "$current" != "$version" && "$(printf '%s\n%s\n' "$version" "$current" | sort -V | head -n1)" == "$version" ]]; then
        if [[ "$owner" == dotfiles && "$FORCE" != true ]]; then
            warn "elan $current is newer than the pin $version; kept"
            exit 2
        fi
        error "Refusing to downgrade elan $current to $version; keep the newer commands or review a newer pin"
        exit 1
    fi
    if [[ "$FORCE" != true && "$current" == "$version" && -x "$target/lean" && -x "$target/lake" ]]; then
        success "elan $version is installed"
        exit 2
    fi
fi
[[ ! -L "$HOME/.elan" && ! -L "$target" ]] || { error "Refusing to replace a symlinked elan home or bin directory"; exit 1; }

stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
artifact="$(versions_field elan artifact)"
download_https "https://github.com/leanprover/elan/releases/download/$pin/$artifact" "$stage/archive.tar.gz"
verify_sha256 "$stage/archive.tar.gz" "$(versions_field elan sha256)"
validate_tar_archive "$stage/archive.tar.gz"
mkdir "$stage/installer"
tar -xzf "$stage/archive.tar.gz" -C "$stage/installer"
[[ -f "$stage/installer/elan-init" && ! -L "$stage/installer/elan-init" ]] || { error "elan archive has no installer"; exit 1; }
env ELAN_HOME="$stage/home" "$stage/installer/elan-init" -y --no-modify-path --default-toolchain none
installed="$("$stage/home/bin/elan" --version | version_token)"
[[ "$installed" == "$version" && -x "$stage/home/bin/lean" && -x "$stage/home/bin/lake" ]] \
    || { error "Staged elan is incomplete or differs from $pin"; exit 1; }
atomic_replace_tree elan "$stage/home/bin" "$target" elan
ledger_record elan yes dotfiles installed "elan $version" "$target/elan" "${TOOL_UPDATE_CONTRACT[elan]}"
success "elan $version installed; projects select Lean through lean-toolchain"
