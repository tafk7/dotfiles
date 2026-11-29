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
    _dotfiles_env_current="v2|${#DOTFILES_DIR}:$DOTFILES_DIR|${#HOME}:$HOME|$revision|"
    for file in "${inputs[@]}"; do
        _dotfiles_env_current+="${#file}:$file|"
    done
    _dotfiles_env_cache_hit=1
    # No cache, reads or writes are needed for a Git checkout without inputs.
    (( ${#inputs[@]} )) || return 0
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v2"
    local saved reference rest size seconds nano content rc valid=1
    local pattern='^ref\.(0|[1-9][0-9]{0,9})\.-?[0-9]+\.[0-9]{9}\.[A-Za-z0-9]{10}\.[0-9]+$'
    saved="$_dotfiles_env_current"
    if [[ -f "$cache/current" && -r "$cache/current" && -O "$cache/current" && ! -L "$cache/current" ]]; then
        # One opened snapshot: an atomic rename cannot splice two indexes.
        {
            IFS= read -r -d '' content || valid=0
            [[ "$content" == "$saved" ]] || valid=0
            if (( valid )); then
                for file in "${inputs[@]}"; do
                    IFS= read -r -d '' reference || { valid=0; break; }
                    [[ "$reference" =~ $pattern ]] || { valid=0; break; }
                    reference="$cache/$reference"
                    [[ -f "$reference" && -O "$reference" && ! -L "$reference" && ! -s "$reference" \
                        && ! "$file" -nt "$reference" && ! "$reference" -nt "$file" ]] || { valid=0; break; }
                    rest="${reference##*/ref.}"
                    size="${rest%%.*}" rest="${rest#*.}"
                    # Keep read's count within its signed integer range, and
                    # reject noncanonical/oversized corrupt records quietly.
                    (( size < 2147483647 )) || { valid=0; break; }
                    seconds="${rest%%.*}" rest="${rest#*.}"
                    nano="${rest%%.*}"
                    # C locale counts bytes. Bash stops at NUL (rejecting binary
                    # inputs); Zsh preserves it. Neither can hide growth by
                    # dropping a newline or scan past size+1 bytes.
                    content="" rc=0
                    if [[ -n "${ZSH_VERSION:-}" ]]; then
                        IFS= read -r -u 0 -k "$(( size + 1 ))" content < "$file" || rc=$?
                    else
                        IFS= read -r -d '' -n "$(( size + 1 ))" content < "$file" || rc=$?
                    fi
                    (( rc == 1 && ${#content} == size )) || { valid=0; break; }
                    _dotfiles_env_current+="$size:$seconds:$nano|"
                done
                # Both extra complete records and unterminated tails are corrupt.
                content=""
                if IFS= read -r -d '' content || [[ -n "$content" ]]; then valid=0; fi
            fi
        } 2>/dev/null < "$cache/current" || valid=0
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
        size="${line%%:*}" rest="${line#*:}"
        seconds="${rest%%:*}" rest="${rest#*:}"
        nano="${rest#*.}" nano="${nano%% *}"
        _dotfiles_env_metadata+=("$size.$seconds.$nano")
        _dotfiles_env_dates+=("$rest")
        _dotfiles_env_current+="$size:$seconds:$nano|"
        count=$(( count + 1 ))
    done < <(export LC_ALL=C TZ=UTC; exec stat -L -c '%s:%Y:%y' -- "${inputs[@]}" 2>/dev/null)
    (( count == ${#inputs[@]} )) || _dotfiles_env_current=""
    return 0
}
