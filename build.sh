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
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"' || true)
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
[[ -x "$bin" ]] || { echo "build failed"; exit 1; }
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
built_archs=$(lipo -archs "$exe")
if [[ "$built_archs" != "arm64" ]]; then
  echo "error: expected arm64-only binary, got: $built_archs" >&2
  exit 1
fi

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

# Stage headless mls-cli alongside MultiLockOnSystem when built.
cli_exe=""
if [[ -x "$cli_bin" ]]; then
  cli_exe="$app/Contents/MacOS/mls-cli"
  cp "$cli_bin" "$cli_exe"
  cli_archs=$(lipo -archs "$cli_exe")
  if [[ "$cli_archs" != "arm64" ]]; then
    echo "error: expected arm64-only mls-cli binary, got: $cli_archs" >&2
    exit 1
  fi
  strip_build_rpaths "$cli_exe"
fi

# Preserve SwiftPM-generated AppIntents metadata when emitted.
for intents_meta in \
  "$bin_dir/Metadata.appintents" \
  "$bin_dir/${target_name}_${target_name}.bundle/Metadata.appintents"; do
  if [[ -d "$intents_meta" ]]; then
    cp -R "$intents_meta" "$app/Contents/Resources/Metadata.appintents"
    break
  fi
done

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

xattr -cr "$app"
sign_args=(--force --sign "$identity")
if [[ "$identity" == "-" ]]; then
  echo "warning: signing ad-hoc (-). Set SIGN_IDENTITY for certificate signing." >&2
fi
if (( release_signing )); then
  sign_args+=(--options runtime --timestamp --entitlements "$here/tools/entitlements.plist")
fi
if [[ -n "$cli_exe" && -x "$cli_exe" ]]; then
  codesign "${sign_args[@]}" "$cli_exe" || {
    rc=$?
    echo "error: mls-cli signing failed (exit $rc)" >&2
    exit "$rc"
  }
fi
codesign "${sign_args[@]}" "$app" || {
  rc=$?
  echo "error: app signing failed (exit $rc)" >&2
  exit "$rc"
}
codesign --verify --strict --verbose=2 "$app"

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
  sleep 0.5
  open "$installed_app"
fi
