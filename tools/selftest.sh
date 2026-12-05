#!/bin/zsh
# Runs the in-app self-test against a fresh store in /tmp. Exit code 0 when every check passes.
set -u
rm -rf "$HOME/Library/Saved Application State/com.mobiusgt.multi-lock-on-system.savedState"
store="/tmp/MultiLockOnSystem-self.store"
rm -f "$store" "$store-shm" "$store-wal"
APP_STORE="$store" "$HOME/Applications/Multi Lock-on System.app/Contents/MacOS/MultiLockOnSystem" --selftest
