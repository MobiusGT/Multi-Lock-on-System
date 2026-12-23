# Sourced by tools/snap.sh and tools/selftest.sh, so an automated run never touches your saved window size, settings or
# Application Support.
#
# macOS files preferences by bundle ID, and a different home folder does not change that. So the run uses a copy of the
# app with an ID and a home of its own, and both are gone afterwards. On APFS the copy takes no space.
#
#   isolate_app <app> <name>    sets $gate_home and $gate_app
#   $gate_app/Contents/MacOS/… run with HOME and CFFIXED_USER_HOME set to $gate_home

real_id="com.mobiusgt.multi-lock-on-system"

saved_preferences() { defaults export "$real_id" - 2>/dev/null | shasum || true; }

isolate_app() {
  gate_id="$real_id.$2"
  gate_home=$(mktemp -d "${TMPDIR:-/tmp}/mlos-$2.XXXXXX")
  gate_app="$gate_home/Applications/${1:t}"
  mkdir -p "$gate_home/Applications" "$gate_home/Library/Preferences"
  cp -cR "$1" "$gate_app" 2>/dev/null || { rm -rf "$gate_app"; ditto "$1" "$gate_app"; }
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $gate_id" "$gate_app/Contents/Info.plist"
  codesign --force --sign - --preserve-metadata=entitlements,flags "$gate_app" 2>/dev/null
  preferences_before=$(saved_preferences)
}

remove_isolated_app() {
  [[ -n "${gate_home:-}" ]] || return 0
  defaults delete "$gate_id" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$gate_id.plist"
  rm -rf "$HOME/Library/Saved Application State/$gate_id.savedState" "$gate_home"
  if [[ "$(saved_preferences)" == "$preferences_before" ]]; then
    echo "Your saved preferences: unchanged"
  else
    echo "Your saved preferences: changed during this run. If the app was not open, please check $1" >&2
  fi
}
