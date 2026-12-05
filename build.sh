#!/bin/zsh
# Builds Multi Lock-on System and installs ~/Applications/Multi Lock-on System.app.
# Build products live in ~/Library/Developer/MultiLockOnSystem, outside the repo.
# App Sandbox is intentionally disabled so the app can invoke ffmpeg, ffprobe, uv,
# and the local Python worker cleanly.
#
# Usage: ./build.sh            release build, install
#        ./build.sh --debug    debug build, install
#        ./build.sh --open     install, then quit the running copy and open the new one
set -euo pipefail
here=${0:A:h}
target_name="MultiLockOnSystem"
display_name="Multi Lock-on System"
scratch="$HOME/Library/Developer/$target_name/build"
config=release
[[ " $* " == *" --debug "* ]] && config=debug

host_arch=$(uname -m)
if [[ "$host_arch" != "arm64" ]]; then
  echo "error: Multi Lock-on System requires Apple Silicon (arm64) and macOS 26.0 or later (detected: $host_arch)" >&2
  exit 1
fi

identity="${SIGN_IDENTITY:-}"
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
bin=$(swift build --arch arm64 -c "$config" --package-path "$here" --scratch-path "$scratch" --show-bin-path)/$target_name
[[ -x "$bin" ]] || { echo "build failed"; exit 1; }
stale=$(find "$here/Sources" -name '*.swift' -newer "$bin" | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build --arch arm64 -c "$config" --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error" | head -20
  exit 1
fi

app="$HOME/Applications/$display_name.app"
mkdir -p "$HOME/Applications"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/$target_name"
built_archs=$(lipo -archs "$app/Contents/MacOS/$target_name")
if [[ "$built_archs" != "arm64" ]]; then
  echo "error: expected arm64-only binary, got: $built_archs" >&2
  exit 1
fi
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

# Bundle Python worker sources (excluding .venv and caches) + deterministic worker-manifest.json.
if [[ -d "$here/worker" ]]; then
  dest_worker="$app/Contents/Resources/worker"
  mkdir -p "$dest_worker"
  rsync -a \
    --exclude '.venv' \
    --exclude '__pycache__' \
    --exclude '.pytest_cache' \
    --exclude '.ruff_cache' \
    --exclude '.mypy_cache' \
    --exclude '.DS_Store' \
    --exclude '*.pyc' \
    "$here/worker/" "$dest_worker/"
  python3 - "$dest_worker" <<'PY'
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
codesign --force --sign "$identity" "$app" 2>&1 | grep -v "replacing existing signature" || true
echo "installed $app (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  osascript -e "quit app \"$display_name\"" 2>/dev/null || true
  sleep 0.5
  open "$app"
fi
