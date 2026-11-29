#!/bin/bash
# Read-only discovery shared by startup and the audit. Matching references need
# only builtins; misses collect metadata for the separate cache writer.
# Input values never enter the fingerprint or the cache.
_dotfiles_env_fingerprint() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global no_nomatch no_null_glob
    local gitdir="${DOTFILES_DIR:-}/.git" common head="" revision="" ref line file
    local LC_ALL=C failglob=0 nullglob=0 count=0 directory_link=0 linked=0 captured slot identity target date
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
    if [[ -n "${BASH_VERSION:-}" ]]; then
        if shopt -q failglob; then failglob=1; fi
        if shopt -q nullglob; then nullglob=1; fi
        shopt -u failglob nullglob
    fi
    fragments=("$HOME"/.shell.env.d/*.sh)
    if (( failglob )); then shopt -s failglob; fi
    if (( nullglob )); then shopt -s nullglob; fi
    for file in "${fragments[@]}"; do
        [[ ! -f "$file" || ! -r "$file" ]] || inputs+=("$file")
    done
    _dotfiles_env_current="v4|${#DOTFILES_DIR}:$DOTFILES_DIR|${#HOME}:$HOME|$revision|"
    for file in "${inputs[@]}"; do
        _dotfiles_env_current+="${#file}:$file|"
    done
    _dotfiles_env_cache_hit=1
    _dotfiles_env_racy=0
    # No cache, reads or writes are needed for a Git checkout without inputs.
    (( ${#inputs[@]} )) || return 0
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/env-v4"
    local saved reference rest seconds nano content valid=1
    local pattern='^(ref\.-?[0-9]+\.[0-9]+\.(link\.[0-9]+\.[0-9]+\.)?[A-Za-z0-9]+\.[0-9]+\|)+$'
    [[ ! -L "$HOME/.shell.env.d" ]] || directory_link=1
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
                linked=0
                if [[ -L "$file" ]] || { (( directory_link )) && [[ "$file" == "$HOME/.shell.env.d/"* ]]; }; then linked=1; fi
                content="${reference#ref.}"
                seconds="${content%%.*}" content="${content#*.}"
                nano="${content%%.*}" content="${content#*.}"
                if (( linked )); then
                    [[ "$content" == link.* && "$file" -ef "$cache/$reference.target" ]] || { valid=0; break; }
                    identity="${content#link.}"
                    target="${identity#*.}"
                    _dotfiles_env_current+="${seconds}:${nano}:link:${identity%%.*}:${target%%.*}|"
                else
                    [[ "$content" != link.* ]] || { valid=0; break; }
                    _dotfiles_env_current+="$seconds:$nano|"
                fi
            done
            [[ -z "$rest" ]] || valid=0
        fi
    else
        valid=0
    fi
    (( valid )) && return 0

    _dotfiles_env_cache_hit=0
    valid=1
    _dotfiles_env_input_names="$saved"
    _dotfiles_env_files=("${inputs[@]}")
    _dotfiles_env_metadata=() _dotfiles_env_dates=() _dotfiles_env_targets=()
    _dotfiles_env_current="$saved"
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
        file="${inputs[slot]}" target=""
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
    done < <(export LC_ALL=C TZ=UTC; exec stat -L -c '%Y|%y|%d:%i' -- "${inputs[@]}" 2>/dev/null)
    # A racy parent's partial value must also miss after the input ages.
    (( _dotfiles_env_racy == 0 )) || _dotfiles_env_current+="racy|"
    (( valid && count == ${#inputs[@]} )) || _dotfiles_env_current=""
    return 0
}
