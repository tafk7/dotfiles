#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/tests/lib/harness.sh"
fixture_init
trap fixture_cleanup EXIT
export PATH="$TEST_ROOT/bin:$TEST_SYSTEM_PATH"
export GIT_CONFIG_NOSYSTEM=1
unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_COUNT GIT_DIR GIT_WORK_TREE
source "$ROOT/setup.sh"

# Exercise the rendered include and Git's effective configuration in a new
# repository, so reconciling the portable file must deliver both settings.
process_git_config "$ROOT/configs/gitconfig" "$HOME/.gitconfig" >/dev/null
git init -q --initial-branch=main "$TEST_ROOT/repo"
cd "$TEST_ROOT/repo"
assert_eq "$(git config --get core.fsync || true)" all "repository durability components"
assert_eq "$(git config --get core.fsyncMethod || true)" fsync "repository durability method"

export GIT_AUTHOR_NAME='Durability Fixture' GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
printf 'committed content\n' > sample.txt
git add sample.txt 2>"$TEST_ROOT/git.err"
if command -v strace >/dev/null 2>&1; then
    strace -f -qq -e trace=fsync,fdatasync -o "$TEST_ROOT/commit.trace" \
        git commit -q -m 'Record sample' 2>>"$TEST_ROOT/git.err"
    grep -Eq '(fsync|fdatasync)\([^)]*\)[[:space:]]*=[[:space:]]*0' "$TEST_ROOT/commit.trace" \
        || fail 'git-durability-flush: commit made no successful flush call'
    printf 'git-durability-flush: ok\n'
else
    git commit -q -m 'Record sample' 2>>"$TEST_ROOT/git.err"
    printf 'SKIP: git-durability-flush (strace unavailable)\n'
fi
[[ ! -s "$TEST_ROOT/git.err" ]] || fail "Git rejected durability settings: $(cat "$TEST_ROOT/git.err")"
assert_eq "$(git show HEAD:sample.txt)" 'committed content' "committed contents"
git fsck --full >/dev/null

# The user's local include follows the portable defaults and survives a render.
git config --file "$HOME/.gitconfig.local" core.fsync committed
assert_eq "$(git config --get core.fsync)" committed "user-local durability override"
process_git_config "$ROOT/configs/gitconfig" "$HOME/.gitconfig" >/dev/null
assert_eq "$(git config --get core.fsync)" committed "user-local override after reconciliation"

# A repository-specific choice still wins over the user's local include.
git config --local core.fsync none
process_git_config "$ROOT/configs/gitconfig" "$HOME/.gitconfig" >/dev/null
assert_eq "$(git config --get core.fsync)" none "repository override after reconciliation"
printf 'git-durability: ok\n'
