#!/bin/bash
# Loaded only on a cache miss, after environment composition. The reader and
# audit never write. References are immutable; current is an atomic snapshot.
# shellcheck disable=SC2154  # arrays populated by env-fingerprint.sh
_dotfiles_env_store() (
    [[ -n "$_dotfiles_env_current" ]] || return 0
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v2"
    local stage file reference candidate metadata date i=0 slot nomatch=0
    local pattern='^ref\.(0|[1-9][0-9]{0,9})\.-?[0-9]+\.[0-9]{9}\.[A-Za-z0-9]{10}\.[0-9]+$'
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
        if [[ -n "${ZSH_VERSION:-}" ]] && [[ -o nomatch ]]; then
            nomatch=1
            unsetopt nomatch
        fi
        matches=("$cache"/ref."$metadata".*)
        (( nomatch == 0 )) || setopt nomatch
        reference=""
        for candidate in "${matches[@]}"; do
            [[ "${candidate##*/}" =~ $pattern && -f "$candidate" && -O "$candidate" && ! -L "$candidate" && ! -s "$candidate" \
                && ! "$file" -nt "$candidate" && ! "$candidate" -nt "$file" ]] || continue
            reference="$candidate"
            break
        done
        if [[ -n "$reference" ]]; then
            references+=("${reference##*/}")
            i=$(( i + 1 ))
            continue
        fi
        reference="$cache/ref.$metadata.${stage##*/}.$i"
        : > "$stage/reference" || return 0
        # Use the captured date, never touch -r on the possibly changed input.
        LC_ALL=C TZ=UTC touch -d "$date" -- "$stage/reference" 2>/dev/null || return 0
        mv -T -- "$stage/reference" "$reference" 2>/dev/null || return 0
        references+=("${reference##*/}")
        i=$(( i + 1 ))
    done
    printf '%s\0' "$_dotfiles_env_input_names" "${references[@]}" > "$stage/index" || return 0
    mv -fT -- "$stage/index" "$cache/current" 2>/dev/null || return 0
    return 0
)
