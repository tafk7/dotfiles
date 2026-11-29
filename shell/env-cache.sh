#!/bin/bash
# Loaded only on metadata or composition misses. Capture is read-only; the
# writer publishes immutable references and an atomic index after composition.
# shellcheck disable=SC2154  # arrays populated by env-fingerprint.sh
_dotfiles_env_capture() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global no_nomatch no_null_glob no_posix_strings
    local directory_link="$1" valid=1 count=0 captured seconds nano line rest date identity slot file target
    local LC_ALL=C
    _dotfiles_env_metadata=() _dotfiles_env_dates=() _dotfiles_env_targets=()
    _dotfiles_env_current="$_dotfiles_env_input_names"
    # Integer epoch seconds are builtins in Bash and in Zsh's datetime module.
    # Keep recent inputs racy for at least a full coarse filesystem clock tick.
    captured="${EPOCHSECONDS:-}"
    if [[ -z "$captured" ]]; then
        if [[ -n "${BASH_VERSION:-}" ]]; then
            printf -v captured '%(%s)T' -1 2>/dev/null || captured=""
        elif [[ -n "${ZSH_VERSION:-}" ]]; then
            zmodload zsh/datetime 2>/dev/null || true
            captured="${EPOCHSECONDS:-}"
        fi
    fi
    case "$captured" in ''|*[!0-9]*) captured=""; _dotfiles_env_racy=1 ;; esac
    # Cold/changed/corrupt cache only. Capture timestamps before sourcing, so
    # an edit during composition cannot acquire a falsely current reference.
    while IFS= read -r line; do
        seconds="${line%%|*}" rest="${line#*|}"
        date="${rest%%|*}" identity="${rest#*|}"
        nano="${date#*.}" nano="${nano%% *}"
        slot=$count
        [[ -z "${ZSH_VERSION:-}" ]] || slot=$(( count + 1 ))
        file="${_dotfiles_env_files[slot]}" target=""
        if [[ -L "$file" ]] || { (( directory_link )) && [[ "$file" == "$HOME/.shell.env.d/"* ]]; }; then
            IFS= read -r -d '' target < <(readlink -fz -- "$file" 2>/dev/null) || valid=0
            _dotfiles_env_metadata+=("$seconds.$nano.link.${identity/:/.}")
            _dotfiles_env_current+="${seconds}:${nano}:link:$identity|"
        else
            _dotfiles_env_metadata+=("$seconds.$nano")
            _dotfiles_env_current+="$seconds:$nano|"
        fi
        _dotfiles_env_dates+=("$date") _dotfiles_env_targets+=("$target")
        if [[ -n "$captured" ]] && (( seconds >= captured - 1 && seconds <= captured + 1 )); then _dotfiles_env_racy=1; fi
        count=$(( count + 1 ))
    done < <(export LC_ALL=C TZ=UTC; exec stat -L -c '%Y|%y|%d:%i' -- "${_dotfiles_env_files[@]}" 2>/dev/null)
    # A racy parent's partial value must also miss after the input ages.
    (( _dotfiles_env_racy == 0 )) || _dotfiles_env_current+="racy|"
    (( valid && count == ${#_dotfiles_env_files[@]} )) || _dotfiles_env_current=""
    return 0
}

# The audit never calls the writer.
_dotfiles_env_store() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global no_nomatch no_null_glob no_posix_strings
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
