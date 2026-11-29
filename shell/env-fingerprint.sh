#!/bin/bash
# Read-only discovery shared by startup and the audit. Matching references need
# only builtins; misses collect metadata for the separate cache writer.
# Input values never enter the fingerprint or the cache.
_dotfiles_env_fingerprint() {
    local gitdir="${DOTFILES_DIR:-}/.git" common head="" revision="" ref line file
    local LC_ALL=C nomatch=0 count=0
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
        for file in shell/env.sh shell/env-fingerprint.sh shell/env-cache.sh shell/env-path.sh shell/env-runtime.sh entry/profile.sh; do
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
    _dotfiles_env_current="v3|${#DOTFILES_DIR}:$DOTFILES_DIR|${#HOME}:$HOME|$revision|"
    for file in "${inputs[@]}"; do
        _dotfiles_env_current+="${#file}:$file|"
    done
    _dotfiles_env_cache_hit=1
    # No cache, reads or writes are needed for a Git checkout without inputs.
    (( ${#inputs[@]} )) || return 0
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v3"
    local saved reference rest seconds nano content valid=1
    local pattern='^(ref\.-?[0-9]+\.[0-9]+\.[A-Za-z0-9]+\.[0-9]+\|)+$'
    saved="$_dotfiles_env_current"
    if [[ -f "$cache/current" && -r "$cache/current" && -O "$cache/current" && ! -L "$cache/current" ]]; then
        # One read holds one atomic snapshot. EOF is expected; an embedded NUL
        # is corrupt. Length-prefixed input names may contain newlines or '|'.
        content=""
        if IFS= read -r -d '' content 2>/dev/null < "$cache/current"; then valid=0; fi
        [[ "$content" == "$saved"* ]] || valid=0
        rest="${content#"$saved"}"
        # Validate all reference names once: no foreign paths or partial records.
        [[ "$rest" =~ $pattern ]] || valid=0
        if (( valid )); then
            for file in "${inputs[@]}"; do
                reference="${rest%%|*}" rest="${rest#*|}"
                [[ -n "$reference" && -e "$cache/$reference" \
                    && ! "$file" -nt "$cache/$reference" && ! "$cache/$reference" -nt "$file" ]] || { valid=0; break; }
                content="${reference#ref.}"
                seconds="${content%%.*}" content="${content#*.}"
                nano="${content%%.*}"
                _dotfiles_env_current+="$seconds:$nano|"
            done
            [[ -z "$rest" ]] || valid=0
        fi
    else
        valid=0
    fi
    (( valid )) && return 0

    _dotfiles_env_cache_hit=0
    _dotfiles_env_input_names="$saved"
    _dotfiles_env_files=("${inputs[@]}")
    _dotfiles_env_metadata=() _dotfiles_env_dates=()
    _dotfiles_env_current="$saved"
    # Cold/changed/corrupt cache only. Capture timestamps before sourcing, so
    # an edit during composition cannot acquire a falsely current reference.
    while IFS= read -r line; do
        seconds="${line%%:*}" rest="${line#*:}"
        nano="${rest#*.}" nano="${nano%% *}"
        _dotfiles_env_metadata+=("$seconds.$nano")
        _dotfiles_env_dates+=("$rest")
        _dotfiles_env_current+="$seconds:$nano|"
        count=$(( count + 1 ))
    done < <(export LC_ALL=C TZ=UTC; exec stat -L -c '%Y:%y' -- "${inputs[@]}" 2>/dev/null)
    (( count == ${#inputs[@]} )) || _dotfiles_env_current=""
    return 0
}
