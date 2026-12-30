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
packs="$app/Contents/Resources/karaoke_packs"
files=("$packs"/{starter-pack,movement-mega-pack,trail-mega-pack,guide-mega-pack,handoff-mega-pack,sungfx-mega-pack,transition-mega-pack}.mlspack)
for f in "${files[@]}"; do
  [[ -f "$f" && ! -L "$f" && -s "$f" ]] || {
    echo "error: missing, linked or empty karaoke pack $f" >&2
    exit 1
  }
done
/usr/bin/python3 - "${files[@]}" <<'PY'
import json
import sys

def invalid_number(value):
    raise ValueError(f"invalid JSON number {value}")

for path in sys.argv[1:]:
    try:
        with open(path, "rb") as source:
            data = source.read(8388608 + 1)
        if len(data) > 8388608:
            raise ValueError("exceeds 8388608 bytes")
        pack = json.loads(data.decode("utf-8"), parse_constant=invalid_number)
        if not isinstance(pack, dict) or pack.get("format") != "mls-pack":
            raise ValueError("expected mls-pack format")
        if type(pack.get("schemaVersion")) is not int or pack["schemaVersion"] != 1:
            raise ValueError("expected schemaVersion 1")
    except (OSError, ValueError, RecursionError) as error:
        sys.exit(f"error: invalid karaoke pack {path}: {error}")
PY
codesign --verify --strict --verbose=2 "$cli"
codesign --verify --deep --strict --verbose=2 "$app"
echo "PASS — arm64 GUI and mls-cli, Metadata.appintents, license texts, seven bundled karaoke packs, nested CLI and bundle signatures"
