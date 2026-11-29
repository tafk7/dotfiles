#!/bin/bash
# Loaded only on a cache miss, after environment composition. The reader and
# audit never write. References are immutable; current is an atomic snapshot.
# shellcheck disable=SC2154  # arrays populated by env-fingerprint.sh
_dotfiles_env_store() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global no_nomatch no_null_glob
    [[ -n "$_dotfiles_env_current" && "$_dotfiles_env_racy" == 0 ]] || return 0
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v4" ancestor
    ancestor="$cache"
    while [[ ! -e "$ancestor" && ! -L "$ancestor" ]]; do
        case "$ancestor" in
            /*) ancestor="${ancestor%/*}"; ancestor="${ancestor:-/}" ;;
            */*) ancestor="${ancestor%/*}" ;;
            *) ancestor=. ;;
        esac
    done
    [[ -d "$ancestor" && -w "$ancestor" ]] || return 0
    (
    local stage file reference candidate suffix metadata date target identity i=0 slot failglob=0 nullglob=0
    local pattern='^[A-Za-z0-9]+\.[0-9]+$'
    local -a references=() matches=()
    umask 077
    [[ -d "$cache" ]] || mkdir -p -- "$cache" 2>/dev/null || return 0
    [[ -O "$cache" ]] || return 0
    stage=$(mktemp -d "$cache/XXXXXXXXXX" 2>/dev/null) || return 0
    # Cleanup only our staging directory, including interrupted writes.
    trap 'rm -rf -- "$stage"' EXIT
    for file in "${_dotfiles_env_files[@]}"; do
        slot=$i
        [[ -z "${ZSH_VERSION:-}" ]] || slot=$(( i + 1 ))
        metadata="${_dotfiles_env_metadata[slot]}"
        date="${_dotfiles_env_dates[slot]}"
        # Reuse immutable references for unchanged inputs, even if a changed
        # name list or a corrupt index required a new snapshot.
        if [[ -n "${BASH_VERSION:-}" ]]; then
            if shopt -q failglob; then failglob=1; fi
            if shopt -q nullglob; then nullglob=1; fi
            shopt -u failglob nullglob
        fi
        matches=("$cache"/ref."$metadata".*)
        if (( failglob )); then shopt -s failglob; fi
        if (( nullglob )); then shopt -s nullglob; fi
        reference=""
        for candidate in "${matches[@]}"; do
            suffix="${candidate##*/}" suffix="${suffix#"ref.$metadata."}"
            [[ "$suffix" =~ $pattern && -f "$candidate" && -O "$candidate" && ! -L "$candidate" && ! -s "$candidate" \
                && ! "$file" -nt "$candidate" && ! "$candidate" -nt "$file" ]] || continue
            [[ "$metadata" != *.link.* || "$file" -ef "$candidate.target" ]] || continue
            reference="$candidate"
            break
        done
        if [[ -n "$reference" ]]; then
            references+=("${reference##*/}")
            i=$(( i + 1 ))
            continue
        fi
        reference="$cache/ref.$metadata.${stage##*/}.$i"
        if [[ "$metadata" == *.link.* ]]; then
            target="${_dotfiles_env_targets[slot]}"
            identity=$(stat -L -c '%d.%i' -- "$target" 2>/dev/null) || return 0
            [[ "$identity" == "${metadata#*.link.}" ]] || return 0
            ln -s -- "$target" "$stage/target" 2>/dev/null || return 0
            mv -T -- "$stage/target" "$reference.target" 2>/dev/null || return 0
        fi
        : > "$stage/reference" || return 0
        # Use the captured date, never touch -r on the possibly changed input.
        LC_ALL=C TZ=UTC touch -d "$date" -- "$stage/reference" 2>/dev/null || return 0
        mv -T -- "$stage/reference" "$reference" 2>/dev/null || return 0
        references+=("${reference##*/}")
        i=$(( i + 1 ))
    done
    { printf '%s' "$_dotfiles_env_input_names"; printf '%s|' "${references[@]}"; } > "$stage/index" || return 0
    mv -fT -- "$stage/index" "$cache/current" 2>/dev/null || return 0
    return 0
    )
}
