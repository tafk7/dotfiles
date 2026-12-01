#!/bin/bash
# Positional transfer classification, removed forms, and multi-file uploads.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 "$ROOT/tests/lib/updl-positional.py" "${DOTFILES_TEST_ROOT:-$ROOT}"
