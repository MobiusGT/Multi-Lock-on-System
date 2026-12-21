#!/bin/bash
# Verify the installed product independently of the compiler and staging tree.
set -euo pipefail
[[ $# -eq 1 ]] || { echo "usage: tools/check-bundle.sh <bundle.app>" >&2; exit 2; }
app=$1
cli="$app/Contents/MacOS/mls-cli"
for product in "$app/Contents/MacOS/MultiLockOnSystem" "$cli"; do
  [[ -x "$product" && -f "$product" ]] || { echo "error: missing executable $product" >&2; exit 1; }
  archs=$(lipo -archs "$product")
  [[ "$archs" == arm64 ]] || { echo "error: expected arm64-only $product, got $archs" >&2; exit 1; }
done
actions="$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
[[ -f "$actions" && -s "$actions" ]] || { echo "error: missing or empty $actions" >&2; exit 1; }
licenses="$app/Contents/Resources/Licenses"
for text in LICENSE THIRD_PARTY_NOTICES.md \
  PsychoFrame/{LICENSE,THIRD_PARTY_LICENSES.md,COPYING.GPLv2,COPYING.GPLv3,COPYING.LGPLv2.1,FTL.TXT} \
  PsychoFrame/{dav1d,fribidi,harfbuzz,libass,libdvdnav,libdvdread,zimg}.txt; do
  [[ -f "$licenses/$text" && -s "$licenses/$text" ]] || {
    echo "error: missing or empty license text $licenses/$text" >&2
    exit 1
  }
done
codesign --verify --strict --verbose=2 "$cli"
codesign --verify --deep --strict --verbose=2 "$app"
echo "PASS — arm64 GUI and mls-cli, Metadata.appintents, license texts, nested CLI and bundle signatures"
