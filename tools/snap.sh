#!/bin/zsh
# Snapshots of every page in light and dark, with seed data, on a fresh test store.
# Usage: tools/snap.sh            all pages
#        APP_SNAPSHOT_PAGES=capture-queue,settings tools/snap.sh
#        APP_SNAPSHOT_PAGES=stt-stage,settings-dependencies tools/snap.sh   only STT Compare's list, gallery and lightbox,
#                                                                           and only the Dependencies tab
#        APP_SNAPSHOT_PAGES=stt-editing tools/snap.sh  STT Compare with underlined words, song tags, a selection and a drag
#        APP_SNAPSHOT_PAGES=series tools/snap.sh       New Series, the files of a series in Capture & Queue, and the season's
#                                                      opening and names in STT Compare
#        APP_SNAPSHOT_PAGES=season-matrix,settings-engine-hints tools/snap.sh  the Season Progress Matrix, and the sign scan rate
#                                                      hint and the Romanizer in Engines
#        APP_SNAPSHOT_PAGES=preset-saving,settings-dependencies,settings-engine-models tools/snap.sh  the save status, names and
#                                                      sheets of Show Presets, the model lists with the GPU memory limit, and the
#                                                      local model pickers with installed, deleted and no models and the API keys
#        APP_SNAPSHOT_PAGES=stt-classic tools/snap.sh  the mode picker of STT Compare, and Classic with 16:9 and 4:3 video
#        APP_SNAPSHOT_PAGES=stt-frames tools/snap.sh   every view of STT Compare with frame numbers, and with times to compare
#        APP_SNAPSHOT_PAGES=stt-scroll tools/snap.sh   how long the frames of STT Compare take while a list of 460 lines scrolls
#        APP_SNAPSHOT_PAGES=karaoke-scroll tools/snap.sh   Karaoke Library and Customize under the fixed stage
#        APP_SNAPSHOT_PAGES=workspace-scroll tools/snap.sh   Activity Bar updates and available scroll views on all nine tabs
#        APP_SNAPSHOT_PAGES=karaoke-activity APP_SNAPSHOT_SIZE=880x560 tools/snap.sh   both galleries with the Activity Bar
#        APP_SNAPSHOT_SIZE=880x560 tools/snap.sh   main window size in points
#        APP_SNAPSHOT_MODE=dark tools/snap.sh      one of light and dark
#        tools/snap.sh -AppleShowScrollBars Always
# Runs a copy of the installed app with its own bundle ID, so your own window size and settings stay as they are.
set -eu
source "${0:A:h}/isolated-app.zsh"
trap 'remove_isolated_app tools/snap.sh' EXIT
isolate_app "$HOME/Applications/Multi Lock-on System.app" snap
base="${MLS_SNAPSHOT_ROOT:-/tmp}"
mkdir -p "$base"
store="$base/MultiLockOnSystem-test.store"
shots="$base/MultiLockOnSystem-shots"
rm -f "$store" "$store-shm" "$store-wal"
# The app restores a missing store from its backups, so the ones of the last run go too.
rm -rf "$base/Backups/swiftdata"
rm -rf "$shots"
export APP_STORE="$store" APP_SEED=1 APP_SNAPSHOT="$shots"
run_isolated_app "$@"
