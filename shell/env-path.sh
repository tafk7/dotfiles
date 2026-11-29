#!/bin/bash
# Rebuild from the original PATH and preserve directories added by a harness
# after the previous layer ran. This helper is removed after startup.
_dotfiles_env_finish_path() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global no_posix_strings
    local entry output="" seen=":" anchor="" i index had_noglob=0
    local IFS=: inherited_path="${_dotfiles_env_inherited_path:-}" previous_path="${_dotfiles_env_previous_path:-}"
    local -a layer=() inherited=() anchors=() additions=()
    local -A known=()
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        # shellcheck disable=SC2296,SC2206
        layer=("${(@s/:/)PATH}")
        # shellcheck disable=SC2296,SC2206
        inherited=("${(@s/:/)inherited_path}")
    else
        [[ $- != *f* ]] || had_noglob=1
        set -f
        # shellcheck disable=SC2206  # deliberate split, with globbing off
        layer=($PATH)
        # shellcheck disable=SC2206
        inherited=($inherited_path)
        (( had_noglob )) || set +f
    fi
    for entry in "${layer[@]}"; do
        # Prefix keys so literal '*' and '@' directories are ordinary keys.
        [[ -n "$entry" && -z "${known[x$entry]:-}" ]] || continue
        known[x$entry]=1
        output+="${output:+:}$entry"
    done
    export _DOTFILES_ENV_PATH="$output"
    # A fresh tree has no earlier layer output or inherited additions to merge.
    if [[ -z "$previous_path" ]]; then
        export PATH="$output"
        return 0
    fi
    if [[ -n "$previous_path" ]]; then
        # Anchor additions to the nearest preceding layer directory that still
        # exists. Additions before the first one remain first (harness prepend).
        for entry in "${inherited[@]}"; do
            [[ -n "$entry" ]] || continue
            if [[ ":$previous_path:" == *":$entry:"* ]]; then
                [[ ":$output:" != *":$entry:"* ]] || anchor="$entry"
            else
                anchors+=("$anchor")
                additions+=("$entry")
            fi
        done
    fi
    # Walk parallel arrays, accounting for Zsh's default one-based indexing.
    seen=":" output=""
    for entry in "" "${layer[@]}"; do
        if [[ -n "$entry" && "$seen" != *":$entry:"* ]]; then
            seen+="$entry:"
            output+="${output:+:}$entry"
        fi
        for (( i=0; i<${#additions[@]}; i++ )); do
            index=$i
            [[ -z "${ZSH_VERSION:-}" ]] || index=$(( i + 1 ))
            [[ "${anchors[index]}" == "$entry" ]] || continue
            local added="${additions[index]}"
            [[ "$seen" != *":$added:"* ]] || continue
            seen+="$added:"
            output+="${output:+:}$added"
        done
    done
    export PATH="$output"
}
