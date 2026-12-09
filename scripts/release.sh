#!/usr/bin/env bash
# Builds Nira.app (Release), packages it as a DMG and writes the Homebrew cask.
#
#   scripts/release.sh 1.2.0             # build + DMG + cask locally, publish nothing
#   scripts/release.sh 1.2.0 --publish   # also tag, push, create the GitHub release, push the tap
#
# Environment:
#   TAP_DIR          local clone of github.com/dafplant/homebrew-tap (default: ../homebrew-tap)
#   DEVELOPER_ID     optional, e.g. "Developer ID Application: Your Name (TEAMID)".
#                    Set it to sign with Developer ID and notarize. Unset: ad-hoc signed,
#                    so Gatekeeper blocks the first launch.
#   TEAM_ID          required with DEVELOPER_ID.
#   NOTARY_PROFILE   notarytool keychain profile (default: nira-notary). Create it once with
#                    xcrun notarytool store-credentials nira-notary --apple-id … --team-id …
set -euo pipefail

VERSION="${1:-}"
PUBLISH="${2:-}"
REPO="dafplant/Jira-Board-Native"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAP_DIR="${TAP_DIR:-$ROOT/../homebrew-tap}"
NOTARY_PROFILE="${NOTARY_PROFILE:-nira-notary}"
OUT="$ROOT/build/release"
APP="$OUT/Build/Products/Release/Nira.app"
DMG="$OUT/Nira-$VERSION.dmg"

die() { echo "error: $*" >&2; exit 1; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "usage: $0 <version, e.g. 1.2.0> [--publish]"
[[ -z "$PUBLISH" || "$PUBLISH" == "--publish" ]] || die "unknown option: $PUBLISH"
[[ -d "$TAP_DIR/.git" ]] || die "tap clone not found at $TAP_DIR (set TAP_DIR)"
if [[ -n "${DEVELOPER_ID:-}" && -z "${TEAM_ID:-}" ]]; then die "TEAM_ID is required with DEVELOPER_ID"; fi
if [[ "$PUBLISH" == "--publish" ]]; then
  [[ -z "$(git -C "$ROOT" status --porcelain)" ]] || die "working tree not clean"
  ! git -C "$ROOT" rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || die "tag v$VERSION already exists"
fi

BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD)"

echo "==> Building Nira $VERSION ($BUILD_NUMBER)"
SIGN_ARGS=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
if [[ -n "${DEVELOPER_ID:-}" ]]; then
  SIGN_ARGS=(CODE_SIGN_IDENTITY="$DEVELOPER_ID" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$TEAM_ID"
             ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp)
fi
rm -rf "$OUT/Build/Products/Release"
xcodebuild -project "$ROOT/JiraNative.xcodeproj" -scheme JiraNative -configuration Release \
  -derivedDataPath "$OUT" -destination "generic/platform=macOS" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  "${SIGN_ARGS[@]}" -quiet build
[[ -d "$APP" ]] || die "build produced no app at $APP"

echo "==> Packaging $DMG"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Nira $VERSION" -srcfolder "$STAGE" -format UDZO -fs HFS+ -quiet "$DMG"

if [[ -n "${DEVELOPER_ID:-}" ]]; then
  echo "==> Notarizing"
  codesign --sign "$DEVELOPER_ID" --timestamp "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"

echo "==> Writing cask to $TAP_DIR/Casks/nira.rb"
mkdir -p "$TAP_DIR/Casks"
cat > "$TAP_DIR/Casks/nira.rb" <<EOF
cask "nira" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$REPO/releases/download/v#{version}/Nira-#{version}.dmg"
  name "Nira"
  desc "Native macOS client for Jira Cloud boards"
  homepage "https://github.com/$REPO"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sequoia"

  app "Nira.app"

  zap trash: "~/Library/Preferences/com.dafplant.nira.plist"
end
EOF

if [[ "$PUBLISH" != "--publish" ]]; then
  echo
  echo "Built $DMG"
  echo "sha256 $SHA"
  echo "Nothing published. Re-run with --publish to tag, release and push the tap."
  exit 0
fi

echo "==> Tagging v$VERSION and creating GitHub release"
git -C "$ROOT" tag -a "v$VERSION" -m "Nira $VERSION"
git -C "$ROOT" push origin "v$VERSION"
gh release create "v$VERSION" "$DMG" --repo "$REPO" --title "Nira $VERSION" --generate-notes

echo "==> Pushing tap"
git -C "$TAP_DIR" add Casks/nira.rb
git -C "$TAP_DIR" commit -m "nira $VERSION"
git -C "$TAP_DIR" push

echo
echo "Released Nira $VERSION. Install: brew install --cask dafplant/tap/nira"
