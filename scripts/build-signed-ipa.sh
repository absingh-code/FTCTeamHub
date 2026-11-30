#!/usr/bin/env bash
set -euo pipefail

team="${FTCTEAMHUB_APPLE_TEAM_ID:?Set the authorized Apple Developer team ID}"
export_options="${FTCTEAMHUB_EXPORT_OPTIONS_PLIST:?Set an absolute path to the team-approved ExportOptions.plist}"
if [[ ! "$team" =~ ^[A-Z0-9]{10}$ || "$export_options" != /* || ! -f "$export_options" ]]; then
  echo "Check the Apple team ID and absolute export options path." >&2
  exit 1
fi
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :teamID' "$export_options")" != "$team" ]]; then
  echo "The export options must name the selected Apple Developer team." >&2
  exit 1
fi
destination="$(/usr/libexec/PlistBuddy -c 'Print :destination' "$export_options" 2>/dev/null || echo export)"
if [[ "$destination" != export ]]; then
  echo "Select file export in ExportOptions.plist." >&2
  exit 1
fi
if ! security find-identity -v -p codesigning | grep -Eq '[1-9][0-9]* valid identities found'; then
  echo "No valid signing identity is available in this keychain." >&2
  exit 1
fi

cd "$(dirname "$0")/.."
git diff --quiet -- Resources/Info.plist || {
  echo "Start from a clean Resources/Info.plist to record the signed source commit." >&2
  exit 1
}
release="$PWD/build/signed/$(date -u +%Y%m%dT%H%M%SZ)-$$"
archive="$release/FTCTeamHub.xcarchive"
mkdir -p "$release"

python3 scripts/configure-firebase.py
test -f Resources/GoogleService-Info.plist || {
  echo "Provide the authorized Firebase configuration for the signing build." >&2
  exit 1
}
xcodegen generate
xcodebuild -project FTCTeamHub.xcodeproj -scheme FTCTeamHub -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" DEVELOPMENT_TEAM="$team" \
  archive 2>&1 | tee "$release/archive.log"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$release/export" \
  -exportOptionsPlist "$export_options" 2>&1 | tee "$release/export.log"

shopt -s nullglob
ipas=("$release/export/"*.ipa)
if [[ "${#ipas[@]}" -ne 1 ]]; then
  echo "Expected one exported iOS archive." >&2
  exit 1
fi
verification="$(mktemp -d)"
trap 'rm -rf "$verification"' EXIT
unzip -tq "${ipas[0]}"
unzip -q "${ipas[0]}" -d "$verification"
app="$verification/Payload/FTCTeamHub.app"
codesign --verify --deep --strict "$app"
codesign -dv "$app" 2>&1 | grep -Fx "TeamIdentifier=$team"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = 'com.wildcircuits36611.teamhub'
shasum -a 256 "${ipas[0]}" | tee "$release/sha256.txt"
git rev-parse HEAD > "$release/commit.txt"
