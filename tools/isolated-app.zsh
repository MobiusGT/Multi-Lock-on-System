# Sourced by tools/snap.sh and tools/selftest.sh, so an automated run never touches your saved window size, settings or
# Application Support.
#
# macOS files preferences by bundle ID, and a different home folder does not change that. So the run uses a copy of the
# app with an ID and a home of its own, and both are gone afterwards. On APFS the copy takes no space.
#
#   isolate_app <app> <name>    sets $gate_home and $gate_app
#   run_isolated_app [args]     runs the copy, waits for it and returns its exit status
#   remove_isolated_app <name>  for `trap … EXIT`: stops the copy with its helper processes, then removes it
#
# Ctrl-C, a closed terminal and `kill` end the script through the same trap, so no copy outlives its script.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

real_id="com.mobiusgt.multi-lock-on-system"

saved_preferences() { defaults export "$real_id" - 2>/dev/null | shasum || true; }

isolate_app() {
  gate_id="$real_id.$2"
  gate_home=$(mktemp -d "${${TMPDIR:-/tmp}%/}/mlos-$2.XXXXXX")
  gate_app="$gate_home/Applications/${1:t}"
  mkdir -p "$gate_home/Applications" "$gate_home/Library/Preferences"
  cp -cR "$1" "$gate_app" 2>/dev/null || { rm -rf "$gate_app"; ditto "$1" "$gate_app"; }
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $gate_id" "$gate_app/Contents/Info.plist"
  codesign --force --sign - --preserve-metadata=entitlements,flags "$gate_app" 2>/dev/null
  preferences_before=$(saved_preferences)
}

run_isolated_app() {
  gate_status=0
  MLS_ISOLATED_INSTANCE=1 HOME="$gate_home" CFFIXED_USER_HOME="$gate_home" "$gate_app/Contents/MacOS/MultiLockOnSystem" "$@" &
  gate_pid=$!
  wait "$gate_pid" || gate_status=$?
  return "$gate_status"
}

# Everything of this run: the app itself and any helper started from its folder. No other process has that random name.
isolated_processes() { pgrep -f "/${gate_home:t}/" || true; }

stop_isolated_app() {
  local signal
  for signal in TERM KILL; do
    [[ -n "$(isolated_processes)" ]] || break
    kill -"$signal" $(isolated_processes) 2>/dev/null || true
    for _ in {1..50}; do
      [[ -n "$(isolated_processes)" ]] || break
      sleep 0.1
    done
  done
  if [[ -n "$(isolated_processes)" ]]; then
    echo "Processes of this run: still running: $(isolated_processes | tr '\n' ' ')" >&2
  elif lsappinfo list 2>/dev/null | grep -qF "/${gate_home:t}/"; then
    echo "Processes of this run: none left, but the Dock still shows its icon" >&2
  else
    echo "Processes of this run: none left"
  fi
}

remove_isolated_app() {
  [[ -n "${gate_home:-}" ]] || return 0
  stop_isolated_app
  defaults delete "$gate_id" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$gate_id.plist"
  rm -rf "$HOME/Library/Saved Application State/$gate_id.savedState" "$gate_home"
  if [[ "$(saved_preferences)" == "$preferences_before" ]]; then
    echo "Your saved preferences: unchanged"
  else
    echo "Your saved preferences: changed during this run. If the app was not open, please check $1" >&2
  fi
}
