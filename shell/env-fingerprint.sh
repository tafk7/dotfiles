#!/bin/bash
# Shared by startup and the read-only audit. Only paths and metadata enter the
# fingerprint; machine-input contents (which may contain secrets) never do.
# Call in the current shell, then remove the private helper after use.
_dotfiles_env_fingerprint() {
    local gitdir="${DOTFILES_DIR:-}/.git" common head="" revision="" ref line file
    local nomatch=0 count=0
    local -a inputs=() fragments=()
    if [[ -f "$gitdir" ]]; then
        IFS= read -r line < "$gitdir" || true
        gitdir="${line#gitdir: }"
        [[ "$gitdir" == /* ]] || gitdir="$DOTFILES_DIR/$gitdir"
    fi
    common="$gitdir"
    if [[ -r "$gitdir/commondir" ]]; then
        IFS= read -r common < "$gitdir/commondir" || true
        [[ "$common" == /* ]] || common="$gitdir/$common"
    fi
    if [[ -r "$gitdir/HEAD" ]]; then
        IFS= read -r head < "$gitdir/HEAD" || true
        if [[ "$head" == 'ref: '* ]]; then
            ref="${head#ref: }"
            if [[ -r "$common/$ref" ]]; then
                IFS= read -r revision < "$common/$ref" || true
            elif [[ -r "$common/packed-refs" ]]; then
                while IFS=' ' read -r line file; do
                    [[ "$file" != "$ref" ]] || { revision="$line"; break; }
                done < "$common/packed-refs"
            fi
        else
            revision="$head"
        fi
    fi
    # Exported copies and benchmark fixtures may have no Git metadata.
    if [[ -z "$revision" ]]; then
        for file in shell/env.sh shell/env-fingerprint.sh shell/env-path.sh shell/env-runtime.sh entry/profile.sh; do
            [[ ! -r "$DOTFILES_DIR/$file" ]] || inputs+=("$DOTFILES_DIR/$file")
        done
    fi
    [[ ! -f "$HOME/.shell.env" || ! -r "$HOME/.shell.env" ]] || inputs+=("$HOME/.shell.env")
    if [[ -n "${ZSH_VERSION:-}" ]] && [[ -o nomatch ]]; then
        nomatch=1
        unsetopt nomatch
    fi
    fragments=("$HOME"/.shell.env.d/*.sh)
    if (( nomatch )); then setopt nomatch; fi
    for file in "${fragments[@]}"; do
        [[ ! -f "$file" || ! -r "$file" ]] || inputs+=("$file")
    done
    _dotfiles_env_current="v1|${#DOTFILES_DIR}:$DOTFILES_DIR|${#HOME}:$HOME|$revision|"
    for file in "${inputs[@]}"; do
        _dotfiles_env_current+="${#file}:$file|"
    done
    # One child, exec'ing one batched stat, and none if there are no inputs.
    # UTC and C locale keep Bash/Zsh and the audit byte-compatible. %y retains
    # subsecond mtimes, so same-size edits within a second are visible too.
    if (( ${#inputs[@]} )); then
        while IFS= read -r line; do
            _dotfiles_env_current+="$line|"
            count=$(( count + 1 ))
        done < <(export LC_ALL=C TZ=UTC; exec stat -L -c '%s:%y' -- "${inputs[@]}" 2>/dev/null)
        # An input disappeared or stat failed: never claim a reusable result.
        (( count == ${#inputs[@]} )) || _dotfiles_env_current=""
    fi
    return 0
}
