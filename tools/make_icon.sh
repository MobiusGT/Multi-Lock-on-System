#!/bin/zsh
# Regenerates standby + active 1024x1024 RGBA PNGs from Icon/source/icon-{standby,active}.{png,jpg,jpeg},
# compiles Icon/AppIcon.icon (dark green standby) into:
#   Resources/Assets.car
#   Resources/AppIcon.icns
# and compiles/exports Icon/AppIconActive.icon (orange/yellow/red active) into properly masked
# macOS Dock-padded runtime assets:
#   Resources/AppIconActiveDock.png      (1024x1024 @2x RGBA, 824x824 Liquid Glass squircle + shadow)
#   Resources/AppIconActiveDock.icns     (compiled multi-resolution active icon bundle)
#   Resources/AppIconStandbyPreview.png  (1024x1024 @2x RGBA matching standby preview for Settings UI)
set -euo pipefail
here=${0:A:h}
repo=${here:h}
source_dir="$repo/Icon/source"
standby_icon="$repo/Icon/AppIcon.icon"
active_icon="$repo/Icon/AppIconActive.icon"
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"

find_source() {
  local base="$1"
  for ext in png jpg jpeg PNG JPG JPEG; do
    if [[ -f "$source_dir/${base}.${ext}" ]]; then
      echo "$source_dir/${base}.${ext}"
      return 0
    fi
  done
  return 1
}

standby_src=$(find_source "icon-standby" || true)
active_src=$(find_source "icon-active" || true)
[[ -n "$standby_src" ]] || { echo "missing Icon/source/icon-standby.{png,jpg,jpeg}"; exit 1; }
[[ -n "$active_src" ]] || { echo "missing Icon/source/icon-active.{png,jpg,jpeg}"; exit 1; }
[[ -x "$ictool" ]] || { echo "ictool not found. Install Xcode 26 or later."; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$repo/Resources" "$standby_icon/Assets" "$active_icon/Assets"

# 1. Convert source artwork to clean 1024x1024 lossless RGBA PNGs.
swift "$here/prepare_icon_assets.swift" rgba "$standby_src" "$standby_icon/Assets/standby.png"
swift "$here/prepare_icon_assets.swift" rgba "$active_src" "$active_icon/Assets/active.png"

# 2. Compile primary Standby Liquid Glass icon (Assets.car + AppIcon.icns) via actool.
mkdir -p "$work/standby_out"
xcrun actool "$standby_icon" --compile "$work/standby_out" --platform macosx \
  --minimum-deployment-target 26.0 --app-icon AppIcon \
  --output-partial-info-plist "$work/standby_out/partial.plist" \
  --output-format human-readable-text --errors --warnings >"$work/standby.log" 2>&1 || { cat "$work/standby.log"; exit 1; }
[[ -f "$work/standby_out/Assets.car" && -f "$work/standby_out/AppIcon.icns" ]] || { cat "$work/standby.log"; echo "actool wrote no standby icon"; exit 1; }
cp "$work/standby_out/Assets.car" "$work/standby_out/AppIcon.icns" "$repo/Resources/"

# 3. Compile Active icon to AppIconActiveDock.icns via actool (copy to temp AppIcon.icon as required by actool).
cp -R "$active_icon" "$work/AppIcon.icon"
mkdir -p "$work/active_out"
xcrun actool "$work/AppIcon.icon" --compile "$work/active_out" --platform macosx \
  --minimum-deployment-target 26.0 --app-icon AppIcon \
  --output-partial-info-plist "$work/active_out/partial.plist" \
  --output-format human-readable-text --errors --warnings >"$work/active.log" 2>&1 || { cat "$work/active.log"; exit 1; }
[[ -f "$work/active_out/AppIcon.icns" ]] || { cat "$work/active.log"; echo "actool wrote no active icon"; exit 1; }
cp "$work/active_out/AppIcon.icns" "$repo/Resources/AppIconActiveDock.icns"

# 4. Render exact macOS 26 Liquid Glass squircles via ictool at 824x824 (412@2x) and place on
#    1024x1024 transparent Dock canvases with standard ~10% margin and subtle Dock drop shadow.
"$ictool" "$active_icon" --export-image --output-file "$work/active-squircle.png" \
  --platform macOS --rendition Default --width 412 --height 412 --scale 2 >/dev/null
swift "$here/prepare_icon_assets.swift" dock "$work/active-squircle.png" "$repo/Resources/AppIconActiveDock.png"

"$ictool" "$standby_icon" --export-image --output-file "$work/standby-squircle.png" \
  --platform macOS --rendition Default --width 412 --height 412 --scale 2 >/dev/null
swift "$here/prepare_icon_assets.swift" dock "$work/standby-squircle.png" "$repo/Resources/AppIconStandbyPreview.png"

echo "wrote Resources/Assets.car, Resources/AppIcon.icns, Resources/AppIconActiveDock.png, Resources/AppIconActiveDock.icns, Resources/AppIconStandbyPreview.png"
