#!/bin/zsh
# Run the in-app self-test against a private, disposable store.
# Uses a copy of the app with its own bundle ID, so your own window size and settings stay as they are.
set -euo pipefail

app="${1:-$HOME/Applications/Multi Lock-on System.app}"
[[ -x "$app/Contents/MacOS/MultiLockOnSystem" ]] || { echo "error: executable missing or not executable: $app" >&2; exit 1; }
codesign --verify --strict "$app"

python="${MLS_SELFTEST_PYTHON:-${0:A:h:h}/worker/.venv/bin/python}"
[[ -x "$python" ]] || { echo "error: set MLS_SELFTEST_PYTHON to a worker interpreter with the romanize extra: $python" >&2; exit 1; }

source "${0:A:h}/isolated-app.zsh"
trap 'remove_isolated_app tools/selftest.sh' EXIT
isolate_app "$app" selftest
store_dir="$gate_home/store"
mkdir -p "$store_dir"
HOME="$gate_home" CFFIXED_USER_HOME="$gate_home" TMPDIR="$store_dir/" MLS_SELFTEST_PYTHON="$python" APP_STORE="$store_dir/self.store" \
  "$gate_app/Contents/MacOS/MultiLockOnSystem" --selftest
