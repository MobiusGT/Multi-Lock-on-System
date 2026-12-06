#!/bin/zsh
# Packages Multi Lock-on System.app into a compressed arm64-only DMG and SHA-256 checksum:
#   dist/Multi-Lock-on-System-<version>-arm64.dmg
#   dist/Multi-Lock-on-System-<version>-arm64.dmg.sha256
#
# Usage:
#   ./tools/make_dmg.sh [version] [--app <path>]
#   ./tools/make_dmg.sh --app <path> [version]
#
# Optional signing & notarization environment variables:
#   DEVELOPER_ID_APP        Developer ID Application identity (ad-hoc `-` when unset)
#   NOTARY_PROFILE          Keychain profile for `xcrun notarytool submit --keychain-profile`
#   NOTARY_KEY_PATH         Path to App Store Connect API .p8 key (or APPLE_NOTARY_KEY_PATH / APPLE_NOTARY_KEY_BASE64)
#   NOTARY_KEY_ID           App Store Connect API Key ID (or APPLE_NOTARY_KEY_ID)
#   NOTARY_ISSUER_ID        App Store Connect API Issuer ID (or APPLE_NOTARY_ISSUER_ID)
set -euo pipefail

here=${0:A:h}
repo=${here:h}
display_name="Multi Lock-on System"
dmg_prefix="Multi-Lock-on-System"

app_arg=""
version_arg=""

usage() {
  cat <<'EOF'
Usage: ./tools/make_dmg.sh [version] [--app <path>]

Options:
  --app <path>   Package an existing .app bundle instead of running ./build.sh
  -h, --help     Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      [[ $# -ge 2 ]] || { echo "error: --app requires a path argument" >&2; exit 2; }
      app_arg="$2"
      shift 2
      ;;
    --app=*)
      app_arg="${1#--app=}"
      [[ -n "$app_arg" ]] || { echo "error: --app requires a non-empty path" >&2; exit 2; }
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$version_arg" ]]; then
        echo "error: unexpected extra argument: $1" >&2
        usage >&2
        exit 2
      fi
      version_arg="$1"
      shift
      ;;
  esac
done

if [[ -z "$app_arg" ]]; then
  echo "Building release app via ./build.sh..."
  "$repo/build.sh"
  app_src="$HOME/Applications/${display_name}.app"
else
  app_src="${app_arg:A}"
fi

if [[ ! -d "$app_src" ]]; then
  echo "error: app bundle not found: $app_src" >&2
  exit 1
fi

plist="$app_src/Contents/Info.plist"
if [[ ! -f "$plist" ]]; then
  echo "error: Info.plist missing in app bundle: $plist" >&2
  exit 1
fi

exec_name=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$plist" 2>/dev/null || true)
if [[ -z "$exec_name" ]]; then
  echo "error: CFBundleExecutable missing in $plist" >&2
  exit 1
fi

if [[ -n "$version_arg" ]]; then
  version="${version_arg#v}"
else
  version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist" 2>/dev/null || true)
  version="${version#v}"
fi
if [[ -z "$version" ]]; then
  echo "error: could not determine version from arguments or Info.plist" >&2
  exit 1
fi

app_bin="$app_src/Contents/MacOS/$exec_name"
if [[ ! -x "$app_bin" ]]; then
  echo "error: app executable missing or not executable: $app_bin" >&2
  exit 1
fi

built_archs=$(lipo -archs "$app_bin")
if [[ "$built_archs" != "arm64" ]]; then
  echo "error: expected strictly arm64-only binary, got: $built_archs" >&2
  exit 1
fi
echo "Verified arm64-only binary: $app_bin"

if [[ -d "$repo/worker" && ! -f "$app_src/Contents/Resources/worker/worker-manifest.json" ]]; then
  echo "error: worker-manifest.json missing in $app_src/Contents/Resources/worker/" >&2
  exit 1
fi

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

staging_dir="$work_dir/dmg-staging"
mkdir -p "$staging_dir"
staged_app="$staging_dir/${display_name}.app"

echo "Staging ${display_name}.app..."
ditto --norsrc "$app_src" "$staged_app"

# Strip stray metadata and extended attributes after every bundle asset copy is complete.
find "$staged_app" -name '.DS_Store' -delete
xattr -cr "$staged_app"

# Final-step signing & strict verification MUST run after all Info.plist, icon, and
# worker-manifest.json copies are complete and before hdiutil create.
if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "Signing app bundle with Developer ID ($DEVELOPER_ID_APP)..."
  codesign --force --deep --options runtime --entitlements "$repo/tools/entitlements.plist" --timestamp --sign "$DEVELOPER_ID_APP" "$staged_app"
  signing_mode="Developer ID ($DEVELOPER_ID_APP)"
else
  echo "Signing app bundle ad-hoc (DEVELOPER_ID_APP not set)..."
  xattr -cr "$staged_app"
  codesign --force --deep --sign - "$staged_app"
  signing_mode="ad-hoc (-)"
fi

echo "Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$staged_app"

ln -s /Applications "$staging_dir/Applications"

dist_dir="$repo/dist"
mkdir -p "$dist_dir"

dmg_name="${dmg_prefix}-${version}-arm64.dmg"
dmg_path="$dist_dir/$dmg_name"
sha_path="${dmg_path}.sha256"
rm -f "$dmg_path" "$sha_path"

echo "Creating compressed UDZO disk image: $dmg_path"
hdiutil create \
  -volname "$display_name" \
  -srcfolder "$staging_dir" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$dmg_path"

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "Signing disk image with Developer ID..."
  codesign --force --timestamp --sign "$DEVELOPER_ID_APP" "$dmg_path"

  notary_profile="${NOTARY_PROFILE:-}"
  notary_key_path="${NOTARY_KEY_PATH:-${APPLE_NOTARY_KEY_PATH:-}}"
  notary_key_id="${NOTARY_KEY_ID:-${APPLE_NOTARY_KEY_ID:-}}"
  notary_issuer_id="${NOTARY_ISSUER_ID:-${APPLE_NOTARY_ISSUER_ID:-}}"

  if [[ -z "$notary_key_path" && -n "${APPLE_NOTARY_KEY_BASE64:-}" ]]; then
    notary_key_path="$work_dir/AuthKey.p8"
    printf '%s' "$APPLE_NOTARY_KEY_BASE64" | base64 --decode > "$notary_key_path"
    chmod 600 "$notary_key_path"
  fi

  if [[ -n "$notary_profile" ]]; then
    echo "Submitting DMG for notarization via keychain profile ($notary_profile)..."
    xcrun notarytool submit "$dmg_path" \
      --keychain-profile "$notary_profile" \
      --wait
    echo "Stapling notarization ticket..."
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"
    signing_mode="${signing_mode} + notarized & stapled"
  elif [[ -n "$notary_key_path" && -n "$notary_key_id" && -n "$notary_issuer_id" ]]; then
    echo "Submitting DMG for notarization via App Store Connect API key..."
    xcrun notarytool submit "$dmg_path" \
      --key "$notary_key_path" \
      --key-id "$notary_key_id" \
      --issuer "$notary_issuer_id" \
      --wait
    echo "Stapling notarization ticket..."
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"
    signing_mode="${signing_mode} + notarized & stapled"
  else
    echo "Note: DEVELOPER_ID_APP is set, but no notarization credentials were provided; skipping notarization."
  fi
fi

(
  cd "$dist_dir"
  shasum -a 256 "$dmg_name" > "${dmg_name}.sha256"
)

echo ""
echo "Packaged DMG successfully:"
echo "  DMG:     $dmg_path"
echo "  SHA-256: $sha_path"
echo "  Digest:  $(cat "$sha_path")"
echo "  Signing: $signing_mode"
