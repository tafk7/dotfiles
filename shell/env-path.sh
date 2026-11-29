#!/bin/bash
# Rebuild from the original PATH and preserve directories added by a harness
# after the previous layer ran. This helper is removed after startup.
_dotfiles_env_finish_path() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global
    local entry output="" seen=":" anchor="" i index had_noglob=0
    local IFS=: inherited_path="${_dotfiles_env_inherited_path:-}" previous_path="${_dotfiles_env_previous_path:-}"
    local -a layer=() inherited=() anchors=() additions=()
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
        [[ -n "$entry" && "$seen" != *":$entry:"* ]] || continue
        seen+="$entry:"
        output+="${output:+:}$entry"
    done
    export _DOTFILES_ENV_PATH="$output"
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
