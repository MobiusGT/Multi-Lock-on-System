#!/bin/zsh
# Builds Multi Lock-on System and installs ~/Applications/Multi Lock-on System.app.
# Build products live in ~/Library/Developer/MultiLockOnSystem, outside the repo.
# App Sandbox is intentionally disabled so the app can invoke ffmpeg, ffprobe, uv,
# and the local Python worker cleanly.
#
# Usage: ./build.sh            release build, install
#        ./build.sh --debug    debug build, install
#        ./build.sh --release  release build with hardened runtime and timestamp
#        ./build.sh --open     install, then quit the running copy and open the new one
set -euo pipefail
here=${0:A:h}
target_name="MultiLockOnSystem"
display_name="Multi Lock-on System"
scratch="$HOME/Library/Developer/$target_name/build"
config=release
release_signing=0
[[ " $* " == *" --release "* ]] && release_signing=1
if [[ " $* " == *" --debug "* ]]; then
  (( ! release_signing )) || { echo "error: --debug and --release are mutually exclusive" >&2; exit 2; }
  config=debug
fi

host_arch=$(uname -m)
if [[ "$host_arch" != "arm64" ]]; then
  echo "error: Multi Lock-on System requires Apple Silicon (arm64) and macOS 27.0 or later (detected: $host_arch)" >&2
  exit 1
fi

identity="${SIGN_IDENTITY:-}"
if (( release_signing )); then
  identity="${identity:-${DEVELOPER_ID_APP:-}}"
fi
[[ -n "$identity" ]] || identity=-

build_log=$(mktemp)
build_ok=1
swift build --arch arm64 -c "$config" --package-path "$here" --scratch-path "$scratch" > "$build_log" 2>&1 || build_ok=0
grep -E "error|warning|Build complete" "$build_log" | grep -v "^\[" || true
rm -f "$build_log"
[[ "$build_ok" == 1 ]] || { echo "build failed"; exit 1; }
bin_dir=$(swift build --arch arm64 -c "$config" --package-path "$here" --scratch-path "$scratch" --show-bin-path)
bin="$bin_dir/$target_name"
cli_bin="$bin_dir/mls-cli"
for product in "$bin" "$cli_bin"; do
  [[ -x "$product" ]] || { echo "error: missing required executable $product" >&2; exit 1; }
  archs=$(lipo -archs "$product")
  [[ "$archs" == arm64 ]] || { echo "error: expected arm64-only $product, got $archs" >&2; exit 1; }
done
stale=$(find "$here/Sources" -name '*.swift' -newer "$bin" | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build --arch arm64 -c "$config" --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error" | head -20
  exit 1
fi

installed_app="$HOME/Applications/$display_name.app"
mkdir -p "$HOME/Applications"
stage_dir=$(mktemp -d "$HOME/Applications/.mlos-build.XXXXXX")
trap 'rm -rf "$stage_dir"' EXIT
app="$stage_dir/$display_name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
exe="$app/Contents/MacOS/$target_name"
cp "$bin" "$exe"

# Remove build-machine search paths before signing.
strip_build_rpaths() {
  local target_bin="$1"
  local rpaths
  rpaths=$(otool -l "$target_bin" | awk '
    $1 == "cmd" { in_rpath = ($2 == "LC_RPATH") }
    in_rpath && $1 == "path" {
      sub(/^[[:space:]]*path[[:space:]]+/, "")
      sub(/ \(offset [0-9]+\)$/, "")
      if (!seen[$0]++) print
    }
  ')
  while IFS= read -r rpath; do
    case "$rpath" in
      @executable_path/../Frameworks) continue ;;
      "$scratch"|"$scratch"/*|"$HOME"|"$HOME"/*|/tmp|/tmp/*|/private/tmp|/private/tmp/*)
        install_name_tool -delete_rpath "$rpath" "$target_bin"
        ;;
    esac
  done <<< "$rpaths"
}
strip_build_rpaths "$exe"

cli_exe="$app/Contents/MacOS/mls-cli"
cp "$cli_bin" "$cli_exe"
strip_build_rpaths "$cli_exe"

# SwiftPM may emit only compiler constants. Extract from this configuration's app
# target exclusively so the CLI, tests and stale products cannot supply metadata.
resources="$app/Contents/Resources"
actions="Metadata.appintents/extract.actionsdata"
for intents_meta in \
  "$bin_dir/${target_name}_${target_name}.bundle" "$bin_dir"; do
  if [[ -s "$intents_meta/$actions" && ! "$intents_meta/$actions" -ot "$bin" ]] && \
     grep -aq 'RunSubtitleQCLintIntent' "$intents_meta/$actions"; then
    cp -R "$intents_meta/Metadata.appintents" "$resources/"
    break
  fi
done
if [[ ! -s "$resources/$actions" ]]; then
  configuration=Release
  [[ "$config" != debug ]] || configuration=Debug
  objects="$scratch/out/Intermediates.noindex/$target_name.build/$configuration/$target_name-p.build/Objects-normal/arm64"
  [[ -d "$objects" ]] || objects="$bin_dir/$target_name.build"
  constants="$stage_dir/app-constants.txt"
  sources="$stage_dir/app-sources.txt"
  if [[ -d "$objects" ]]; then
    find "$objects" -type f -name '*.swiftconstvalues' | sort > "$constants"
  fi
  [[ -s "$constants" ]] || {
    echo "error: no Metadata.appintents or $target_name compiler constants at $objects. Clean and rebuild with full Xcode selected." >&2
    exit 1
  }
  find "$here/Sources/$target_name" -type f -name '*.swift' | sort > "$sources"
  xcrun appintentsmetadataprocessor --output "$resources" \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --module-name "$target_name" --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS --deployment-target 27.0 --target-triple arm64-apple-macos27.0 \
    --source-file-list "$sources" --swift-const-vals-list "$constants" || {
      echo "error: app intent extraction failed. Check the selected Xcode toolchain and MLSAppIntents.swift." >&2
      exit 1
    }
fi
[[ -s "$resources/$actions" ]] || {
  echo "error: missing or empty $actions. Check MLSAppIntents.swift and the application target's compiler constants." >&2
  exit 1
}

sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" "$here/Info.plist.in" > "$app/Contents/Info.plist"

# Compile standby + active icons when Icon/source or icon.json files change.
if [[ -d "$here/Icon/AppIcon.icon" || -d "$here/Icon/source" ]]; then
  car="$here/Resources/Assets.car"
  active_dock="$here/Resources/AppIconActiveDock.png"
  if [[ ! -f "$car" || ! -f "$active_dock" \
        || -n "$(find "$here/Icon/source" -type f -newer "$car" 2>/dev/null | head -1)" \
        || -n "$(find "$here/Icon" -name 'icon.json' -newer "$car" 2>/dev/null | head -1)" ]]; then
    "$here/tools/make_icon.sh"
  fi
  for asset in Assets.car AppIcon.icns AppIconActiveDock.png AppIconActiveDock.icns AppIconStandbyPreview.png; do
    if [[ -f "$here/Resources/$asset" ]]; then
      cp -X "$here/Resources/$asset" "$app/Contents/Resources/"
    fi
  done
fi

# Declarative karaoke packs are optional resources, independent of the worker.
for pack in "$here"/Resources/karaoke_packs/*.mlspack; do
  [[ -f "$pack" && ! -L "$pack" ]] || continue
  mkdir -p "$resources/karaoke_packs"
  cp -X "$pack" "$resources/karaoke_packs/"
done

# Bundle only worker metadata and package sources, then generate the manifest.
if [[ -d "$here/worker" ]]; then
  dest_worker="$app/Contents/Resources/worker"
  mkdir -p "$dest_worker"
  rsync -rt --no-links \
    --include '/pyproject.toml' \
    --include '/uv.lock' \
    --include '/src/' \
    --include '/src/multi_lock_on_system_worker/' \
    --include '/src/multi_lock_on_system_worker/**/' \
    --include '/src/multi_lock_on_system_worker/**.py' \
    --exclude '*' \
    "$here/worker/" "$dest_worker/"
  forbidden=$(find "$dest_worker" \( -name '.env*' -o -name '*.pem' -o -name '*.key' \) -print)
  if [[ -n "$forbidden" ]]; then
    echo "error: forbidden worker resource: $forbidden" >&2
    exit 1
  fi
  /usr/bin/python3 - "$dest_worker" <<'PY'
import hashlib, json, pathlib, sys

root = pathlib.Path(sys.argv[1])
def sha256(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

python_files = {}
for p in sorted(root.rglob("*.py")):
    rel = p.relative_to(root).as_posix()
    python_files[rel] = sha256(p)

pyproject = root / "pyproject.toml"
uv_lock = root / "uv.lock"
manifest = {
    "schemaVersion": 1,
    "pyprojectHash": sha256(pyproject) if pyproject.exists() else "",
    "uvLockHash": sha256(uv_lock) if uv_lock.exists() else "",
    "pythonFiles": python_files,
}
(root / "worker-manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PY
fi

# Bundle the license texts. PsychoFrame's come from its checksummed SwiftPM artifact, so every
# machine and CI copies the same files. check-bundle.sh verifies the full list.
licenses="$resources/Licenses"
deps_licenses="$scratch/artifacts/psycho-frame/PsychoFrameDeps/PsychoFrameDeps.xcframework/Licenses"
[[ -d "$deps_licenses" ]] || { echo "error: missing PsychoFrame license texts at $deps_licenses" >&2; exit 1; }
mkdir -p "$licenses/PsychoFrame"
cp -X "$here/LICENSE" "$here/THIRD_PARTY_NOTICES.md" "$licenses/"
cp -X "$deps_licenses"/* "$licenses/PsychoFrame/"
chmod -R u+w,go-w,a+rX "$licenses"

xattr -cr "$app"
sign_args=(--force --sign "$identity")
if (( release_signing )); then
  sign_args+=(--options runtime --timestamp --entitlements "$here/tools/entitlements.plist")
fi
codesign "${sign_args[@]}" "$cli_exe" || {
  rc=$?
  echo "error: mls-cli signing failed (exit $rc)" >&2
  exit "$rc"
}
codesign "${sign_args[@]}" "$app" || {
  rc=$?
  echo "error: app signing failed (exit $rc)" >&2
  exit "$rc"
}
"$here/tools/check-bundle.sh" "$app"

# Swap existing bundles atomically on macOS. The EXIT trap removes the old copy.
/usr/bin/python3 - "$app" "$installed_app" <<'PY'
import ctypes, os, sys

staged, installed = sys.argv[1:]
if os.path.lexists(installed):
    renamex_np = ctypes.CDLL(None, use_errno=True).renamex_np
    renamex_np.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    RENAME_SWAP = 0x00000002
    if renamex_np(os.fsencode(staged), os.fsencode(installed), RENAME_SWAP):
        err = ctypes.get_errno()
        raise OSError(err, os.strerror(err), installed)
else:
    os.rename(staged, installed)
PY
echo "installed $installed_app (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  osascript -e "quit app \"$display_name\"" 2>/dev/null || true
  # A new copy hands over to one that still runs, so wait until the old one has saved and quit.
  running() { pgrep -f "^$installed_app/Contents/MacOS/$target_name" >/dev/null; }
  for _ in {1..100}; do running || break; sleep 0.1; done
  if running; then
    echo "$display_name is still open. Quit it, then open the new version."
  else
    open "$installed_app"
  fi
fi
