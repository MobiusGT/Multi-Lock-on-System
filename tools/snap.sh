#!/bin/zsh
# Snapshots of every page in light and dark, with seed data, on a fresh test store.
# Usage: tools/snap.sh            all pages
#        APP_SNAPSHOT_PAGES=capture-queue,settings tools/snap.sh
#        tools/snap.sh -AppleShowScrollBars Always
set -u
app="$HOME/Applications/Multi Lock-on System.app/Contents/MacOS/MultiLockOnSystem"
store="/tmp/MultiLockOnSystem-test.store"
shots="/tmp/MultiLockOnSystem-shots"
rm -rf "$HOME/Library/Saved Application State/com.mobiusgt.multi-lock-on-system.savedState"
rm -f "$store" "$store-shm" "$store-wal"
rm -rf "$shots"
APP_STORE="$store" APP_SEED=1 APP_SNAPSHOT="$shots" "$app" "$@"
