#!/bin/bash
# Read-only discovery shared by startup and the audit. Matching references need
# only builtins; misses collect metadata for the separate cache writer.
# Input values never enter the fingerprint or the cache.
_dotfiles_env_fingerprint() {
    [[ -z "${ZSH_VERSION:-}" ]] || setopt local_options no_ksh_arrays no_warn_create_global no_nomatch no_null_glob no_posix_strings
    local gitdir="${DOTFILES_DIR:-}/.git" common head="" revision="" ref line file
    local LC_ALL=C failglob=0 nullglob=0 directory_link=0 identity target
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
    local saved reference rest seconds nano content valid=1 mapfile_loaded=0 mapfile_read=0
    local pattern='^(ref\.-?[0-9]+\.[0-9]+\.(link\.[0-9]+\.[0-9]+\.)?[A-Za-z0-9]+\.[0-9]+\|)+$'
    [[ ! -L "$HOME/.shell.env.d" ]] || directory_link=1
    saved="$_dotfiles_env_current"
    if [[ -f "$cache/current" && -r "$cache/current" && -O "$cache/current" && ! -L "$cache/current" ]]; then
        # One read holds one atomic snapshot. EOF is expected; an embedded NUL
        # is corrupt. Length-prefixed input names may contain newlines or '|'.
        content=""
        # Zsh's ordinary read uses one syscall per byte. The module retains
        # NULs and trailing newlines; leave a caller's own mapfile alone.
        # shellcheck disable=SC2296  # Zsh parameter existence/type flags
        if [[ -n "${ZSH_VERSION:-}" ]] && { (( ! ${+mapfile} )) || [[ "${(t)mapfile}" == association*special* ]]; }; then
            if zmodload -e zsh/mapfile; then mapfile_loaded=1; fi
            # Preserve a preloaded module whose mapfile feature was disabled.
            # shellcheck disable=SC2296  # Zsh parameter existence flag
            if (( ! mapfile_loaded || ${+mapfile} )) && zmodload -F zsh/mapfile p:mapfile 2>/dev/null; then
                # shellcheck disable=SC2154  # special parameter from zsh/mapfile
                content="${mapfile[$cache/current]:-}" 2>/dev/null || valid=0
                mapfile_read=1
                [[ "$content" != *$'\0'* ]] || valid=0
            fi
            # The special parameter can write/delete files. Do not leave it
            # in a caller that had not already loaded this module.
            (( mapfile_loaded )) || zmodload -u zsh/mapfile 2>/dev/null || true
        fi
        if (( ! mapfile_read )); then
            if IFS= read -r -d '' content 2>/dev/null < "$cache/current"; then valid=0; fi
        fi
        # This prefix is literal data, including any glob characters in names.
        # Slicing avoids Bash's costly conversion of a long quoted glob pattern.
        [ "${content:0:${#saved}}" = "$saved" ] || valid=0
        rest="${content:${#saved}}"
        # Validate all reference names once: no foreign paths or partial records.
        [[ "$rest" =~ $pattern ]] || valid=0
        if (( valid )); then
            for file in "${inputs[@]}"; do
                reference="${rest%%|*}" rest="${rest#*|}"
                [[ -n "$reference" && -e "$cache/$reference" \
                    && ! "$file" -nt "$cache/$reference" && ! "$cache/$reference" -nt "$file" ]] || { valid=0; break; }
                # Keep timestamp tails until formatting the fingerprint; the
                # index regex has already validated their field structure.
                seconds="${reference#ref.}" nano="${seconds#*.}" content="${nano#*.}"
                if [[ -L "$file" ]] || { (( directory_link )) && [[ "$file" == "$HOME/.shell.env.d/"* ]]; }; then
                    [[ "$content" == link.* && "$file" -ef "$cache/$reference.target" ]] || { valid=0; break; }
                    identity="${content#link.}"
                    target="${identity#*.}"
                    _dotfiles_env_current+="${seconds%%.*}:${nano%%.*}:link:${identity%%.*}:${target%%.*}|"
                else
                    [[ "$content" != link.* ]] || { valid=0; break; }
                    _dotfiles_env_current+="${seconds%%.*}:${nano%%.*}|"
                fi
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
    source "$DOTFILES_DIR/shell/env-cache.sh" && _dotfiles_env_capture "$directory_link" || _dotfiles_env_current=""
    unset -f _dotfiles_env_capture _dotfiles_env_store
    return 0
}
