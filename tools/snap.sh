#!/bin/zsh
# Snapshots of every page in light and dark, with seed data, on a fresh test store.
# Usage: tools/snap.sh            all pages
#        APP_SNAPSHOT_PAGES=capture-queue,settings tools/snap.sh
#        APP_SNAPSHOT_SIZE=880x560 tools/snap.sh   main window size in points
#        APP_SNAPSHOT_MODE=dark tools/snap.sh      one of light and dark
#        tools/snap.sh -AppleShowScrollBars Always
set -eu
app="$HOME/Applications/Multi Lock-on System.app/Contents/MacOS/MultiLockOnSystem"
base="${MLS_SNAPSHOT_ROOT:-/tmp}"
mkdir -p "$base"
store="$base/MultiLockOnSystem-test.store"
shots="$base/MultiLockOnSystem-shots"
rm -rf "$HOME/Library/Saved Application State/com.mobiusgt.multi-lock-on-system.savedState"
rm -f "$store" "$store-shm" "$store-wal"
rm -rf "$shots"
APP_STORE="$store" APP_SEED=1 APP_SNAPSHOT="$shots" "$app" "$@"
