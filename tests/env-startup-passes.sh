#!/bin/bash
# Every startup checks freshness once, including children of a loaded shell.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 "$ROOT/tests/env-startup-passes.py"
