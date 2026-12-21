#!/bin/zsh
# Run the in-app self-test against a private, disposable store.
set -euo pipefail

app="${1:-$HOME/Applications/Multi Lock-on System.app}"
exe="$app/Contents/MacOS/MultiLockOnSystem"
[[ -x "$exe" ]] || { echo "error: executable missing or not executable: $exe" >&2; exit 1; }
codesign --verify --strict "$app"

python="${MLS_SELFTEST_PYTHON:-${0:A:h:h}/worker/.venv/bin/python}"
[[ -x "$python" ]] || { echo "error: set MLS_SELFTEST_PYTHON to a worker interpreter with the romanize extra: $python" >&2; exit 1; }

store_dir=$(mktemp -d "${TMPDIR:-/tmp}/mlos-selftest.XXXXXX")
trap 'rm -rf "$store_dir"' EXIT
rm -rf "$HOME/Library/Saved Application State/com.mobiusgt.multi-lock-on-system.savedState"
TMPDIR="$store_dir/" MLS_SELFTEST_PYTHON="$python" APP_STORE="$store_dir/self.store" "$exe" --selftest
