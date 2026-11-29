#!/bin/bash
# Shell-input audit reads text and process metadata without sourcing inputs.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
fixture_init
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true; fixture_cleanup' EXIT
source "$ROOT/lib/outcomes.sh"
source "$ROOT/lib/verify.sh"
mkdir -p "$HOME/.shell.env.d" "$HOME/.shell.local.d" "$TEST_ROOT/checkout/.git"
cat > "$HOME/.shell.env" <<'EOF'
# owner: user
export EXAMPLE_API_TOKEN=never-print-this-value
source "$HOME/.shell.env.d/10-tool.sh"
EOF
cat > "$HOME/.shell.env.d/10-tool.sh" <<'EOF'
# owner: example-tool
export EXAMPLE_KEY=another-private-value
tool_function() { :; }
alias tool_alias=true
printf 'also-never-print-this-output\n'
touch "$HOME/audit-must-not-execute"
EOF
printf '# owner: linked-tool\nexport EXAMPLE_PATH=/example\n' > "$TEST_ROOT/checkout/env.sh"
ln -s "$TEST_ROOT/checkout/env.sh" "$HOME/.shell.env.d/20-linked.sh"
printf '# owner: interactive-tool\nalias example=true\n' > "$HOME/.shell.local.d/10-tool.sh"
out="$(verify_shell_inputs)"
for expected in 'owner: user' 'owner: example-tool' 'owner: linked-tool' 'owner: interactive-tool' \
    'symlink into a Git checkout' 'defines functions' 'defines aliases' 'may print' \
    'EXAMPLE_API_TOKEN' 'EXAMPLE_KEY' 'also sourced by ~/.shell.env'; do
    [[ "$out" == *"$expected"* ]] || fail "audit missed $expected: $out"
done
for forbidden in never-print-this-value another-private-value also-never-print-this-output; do
    [[ "$out" != *"$forbidden"* ]] || fail 'audit exposed an input value'
done
[[ ! -e "$HOME/audit-must-not-execute" ]] || fail 'audit executed an input'
[[ "$out" != *$'health\t'* && "$out" != *$'convergence\t'* ]] || fail 'audit flags must be advisory'

# /proc exposes the environment at exec, so the audit names a stale parent
# process, while a process with today's fingerprint is omitted.
rm "$HOME/.shell.env" "$HOME/.shell.env.d/10-tool.sh"
bash --noprofile --norc -c 'source "$DOTFILES_DIR/shell/env.sh"; exec sleep 60' &
current=$!; pids+=("$current")
env _DOTFILES_ENV_FINGERPRINT=old-fingerprint sleep 60 &
stale=$!; pids+=("$stale")
env _DOTFILES_ENV_FINGERPRINT=old-fingerprint DIRENV_DIFF=active-project sleep 60 &
deferred=$!; pids+=("$deferred")
sleep 0.1
out="$(source "$ROOT/shell/env-fingerprint.sh"
    _dotfiles_env_fingerprint
    PYTHONPATH="$ROOT/lib" python3 -c 'import sys; from shell_audit import audit_processes; audit_processes(sys.argv[1], minimum_age=0)' "$_dotfiles_env_current")"
[[ "$out" == *"pid $stale (sleep)"*'new shells will refresh automatically'* ]] || fail "audit missed stale parent: $out"
[[ "$out" != *"pid $current "* ]] || fail "audit marked a current parent stale: $out"
[[ "$out" == *"pid $deferred (sleep)"*'stale under active direnv; refreshes outside it'* ]] || fail "audit missed deferred direnv: $out"
python3 "$ROOT/tests/shell-audit-unit.py"
printf 'shell-audit: ok\n'
