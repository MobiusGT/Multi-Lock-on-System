#!/bin/zsh
# Renders both Icon/AppIcon.icon (Standby) and Icon/AppIconActive.icon (Active) across
# macOS 26 Liquid Glass renditions (Default, Dark, TintedDark, ClearLight at 256pt,
# plus Default at 32pt and 16pt), and writes a side-by-side Dock canvas comparison sheet
# comparing Resources/AppIconStandbyPreview.png and Resources/AppIconActiveDock.png.
set -euo pipefail
here=${0:A:h}
repo=${here:h}
standby_out=${1:-/tmp/MultiLockOnSystem-icon-standby.png}
active_out=${2:-/tmp/MultiLockOnSystem-icon-active.png}
dock_out=${3:-/tmp/MultiLockOnSystem-icon-dock-compare.png}
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$ictool" ]] || { echo "ictool not found. Install Xcode 26 or later."; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

render_sheet() {
  local icon_path="$1"
  local out_path="$2"
  local prefix="$3"
  "$ictool" "$icon_path" --export-image --output-file "$work/${prefix}_1.png" --platform macOS --rendition Default --width 256 --height 256 --scale 2 >/dev/null
  "$ictool" "$icon_path" --export-image --output-file "$work/${prefix}_2.png" --platform macOS --rendition Dark --width 256 --height 256 --scale 2 >/dev/null
  "$ictool" "$icon_path" --export-image --output-file "$work/${prefix}_3.png" --platform macOS --rendition TintedDark --width 256 --height 256 --scale 2 >/dev/null
  "$ictool" "$icon_path" --export-image --output-file "$work/${prefix}_4.png" --platform macOS --rendition ClearLight --width 256 --height 256 --scale 2 >/dev/null
  "$ictool" "$icon_path" --export-image --output-file "$work/${prefix}_5.png" --platform macOS --rendition Default --width 32 --height 32 --scale 2 >/dev/null
  "$ictool" "$icon_path" --export-image --output-file "$work/${prefix}_6.png" --platform macOS --rendition Default --width 16 --height 16 --scale 2 >/dev/null
  swift "$here/icon_sheet.swift" "$out_path" "$work/${prefix}"_{1,2,3,4,5,6}.png
  echo "wrote $out_path"
}

render_sheet "$repo/Icon/AppIcon.icon" "$standby_out" "standby"
render_sheet "$repo/Icon/AppIconActive.icon" "$active_out" "active"

if [[ -f "$repo/Resources/AppIconStandbyPreview.png" && -f "$repo/Resources/AppIconActiveDock.png" ]]; then
  swift "$here/icon_sheet.swift" "$dock_out" "$repo/Resources/AppIconStandbyPreview.png" "$repo/Resources/AppIconActiveDock.png"
  echo "wrote $dock_out"
fi
