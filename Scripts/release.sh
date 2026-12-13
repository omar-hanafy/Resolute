#!/usr/bin/env bash
# Builds an Apple silicon Resolute.app (UNIVERSAL=1 adds Intel) and packages it:
#   dist/Resolute-<version>.zip, dist/Resolute-<version>.dmg, dist/SHA256SUMS, dist/RELEASE-NOTES.md
#
#   XCODE_TEAM=<team id> Scripts/release.sh
#     Signs with the team's Developer ID certificate and has Apple notarize the app, both
#     through the account signed in to Xcode (Settings > Accounts), so no certificate, key
#     or password has to be on this Mac. The disk image holds the notarized app and is not
#     signed itself: no identity here could sign it. When Apple takes longer than the wait,
#     RESUME=1 with the same team takes it up again without building or uploading anew.
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=my-profile Scripts/release.sh
#     Signs with an identity in the keychain and notarizes with notarytool and a keychain
#     profile made with `xcrun notarytool store-credentials`: the zip and the dmg are each
#     submitted to Apple and stapled. Without NOTARY_PROFILE the build is signed with
#     SIGN_IDENTITY and not notarized.
#   Scripts/release.sh
#     Ad hoc signed: for this Mac, since Gatekeeper blocks a downloaded copy.
#   DRY_RUN=1 Scripts/release.sh
#     Packages an ad hoc build to check the packaging itself, as CI does. It asks nothing of
#     the checkout and prints no command to publish.
#
# Anything but a dry run is a release. It stops before building unless CHANGELOG.md has notes
# for the version and the checkout is a full clone with everything committed and pushed, and
# it ends with the command that publishes a draft pinned to the commit that was built.
set -euo pipefail
# shellcheck source=Scripts/lib.sh
source "$(dirname "$0")/lib.sh"
cd "$(dirname "$0")/.."

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
XCODE_TEAM="${XCODE_TEAM:-}"
DRY_RUN="${DRY_RUN:-0}"
RESUME="${RESUME:-0}"

fail() {
  echo "$1" >&2
  exit 1
}

case "$DRY_RUN" in 0 | 1) ;; *) fail "DRY_RUN must be 0 or 1." ;; esac
case "$RESUME" in 0 | 1) ;; *) fail "RESUME must be 0 or 1." ;; esac
if [[ "$DRY_RUN" == 1 ]] && [[ -n "$XCODE_TEAM" || -n "$NOTARY_PROFILE" || "$SIGN_IDENTITY" != "-" || "$RESUME" == 1 ]]; then
  fail "DRY_RUN packages an ad hoc build and sends nothing to Apple: leave out XCODE_TEAM, SIGN_IDENTITY, NOTARY_PROFILE and RESUME."
fi
if [[ -n "$XCODE_TEAM" ]]; then
  [[ "$XCODE_TEAM" =~ ^[A-Z0-9]{10}$ ]] || fail "XCODE_TEAM takes a 10-character Apple team ID, not '$XCODE_TEAM'."
  if [[ "$SIGN_IDENTITY" != "-" || -n "$NOTARY_PROFILE" ]]; then
    fail "XCODE_TEAM signs and notarizes through Xcode's account: leave out SIGN_IDENTITY and NOTARY_PROFILE."
  fi
elif [[ "$RESUME" == 1 ]]; then
  fail "RESUME takes up an XCODE_TEAM release again: set XCODE_TEAM to the same team."
fi
if [[ -n "$NOTARY_PROFILE" ]]; then
  case "$SIGN_IDENTITY" in
    "Developer ID Application:"*) ;;
    *) fail "NOTARY_PROFILE needs SIGN_IDENTITY to be a Developer ID Application identity, not '$SIGN_IDENTITY'." ;;
  esac
fi

VERSION="$(sed -n 's/.*static let string = "\(.*\)".*/\1/p' Sources/ResoluteKit/Version.swift)"
[[ -n "$VERSION" ]] || fail "Sources/ResoluteKit/Version.swift names no version."
COMMIT=""
if [[ "$DRY_RUN" == 0 ]]; then
  check_release_ready "$VERSION" CHANGELOG.md || exit 1
  COMMIT="$(git rev-parse HEAD)"
fi

APP="dist/Resolute.app"
ZIP_NAME="Resolute-$VERSION.zip"
DMG_NAME="Resolute-$VERSION.dmg"
ZIP="dist/$ZIP_NAME"
DMG="dist/$DMG_NAME"
NOTES="dist/RELEASE-NOTES.md"
# What Xcode's account signs, uploads and hands back; kept until the next release so that a
# wait that timed out can be taken up again.
WORK="$PWD/dist/notarization"
ARCHIVE="$WORK/Resolute.xcarchive"

STAGING=""
cleanup() { [[ -z "$STAGING" ]] || rm -rf "$STAGING"; }
trap cleanup EXIT

make_zip() {
  rm -f "$ZIP"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
}

make_dmg() {
  STAGING="$(mktemp -d)"
  ditto "$APP" "$STAGING/Resolute.app"
  ln -s /Applications "$STAGING/Applications"
  create_disk_image "Resolute $VERSION" "$STAGING" "$DMG"
}

# Has Xcode sign dist/Resolute.app with the team's Developer ID certificate and send it to
# Apple, waits for Apple, and puts the notarized, stapled app in its place. The app goes in
# as an archive made by hand: build-app.sh has already given it the hardened runtime, which
# the export keeps.
notarize_through_xcode() {
  local status=0
  if [[ "$RESUME" == 1 ]]; then
    [[ -d "$ARCHIVE" && -f "$WORK/commit" ]] || fail "There is no upload to take up again in dist/notarization: run without RESUME."
    if [[ "$(cat "$WORK/commit")" != "$COMMIT" ]]; then
      fail "The upload in dist/notarization was built from commit $(cat "$WORK/commit"), not the one checked out. Run without RESUME to build and upload this one."
    fi
  else
    rm -rf "$WORK"
    mkdir -p "$ARCHIVE/Products/Applications"
    ditto "$APP" "$ARCHIVE/Products/Applications/Resolute.app"
    write_archive_info "$ARCHIVE" "$XCODE_TEAM"
    write_export_options "$WORK/ExportOptions.plist" "$XCODE_TEAM"
    echo "$COMMIT" > "$WORK/commit"
    echo "Signing for team $XCODE_TEAM and uploading to Apple through Xcode's account…"
    # Run from its own folder: here xcodebuild would find the Swift package.
    if ! (cd "$WORK" && xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$WORK/upload" \
      -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates) > "$WORK/upload.log" 2>&1; then
      grep -v 'Progress [0-9]*%' "$WORK/upload.log" | tail -n 20 >&2 || true
      fail "Xcode could not sign and upload the app; all it said is in dist/notarization/upload.log. The team's account has to be signed in under Xcode > Settings > Accounts."
    fi
  fi
  echo "Waiting for Apple to notarize the app…"
  fetch_notarized_app "$ARCHIVE" "$WORK/notarized" "$WORK/fetch.log" || status=$?
  if (( status == 2 )); then
    fail "The upload is kept in dist/notarization. To take the wait up again: XCODE_TEAM=$XCODE_TEAM RESUME=1 Scripts/release.sh"
  elif (( status != 0 )); then
    exit 1
  fi
  rm -rf "$APP"
  ditto "$WORK/notarized/Resolute.app" "$APP"
  cp "$APP/Contents/Helpers/resolute" dist/resolute
  verify_notarized_app "$APP" "$XCODE_TEAM" || exit 1
}

if [[ -n "$XCODE_TEAM" ]]; then
  [[ "$RESUME" == 1 ]] || Scripts/build-app.sh
  notarize_through_xcode
  make_zip
  make_dmg
  SIGNED="Signed for team $XCODE_TEAM and notarized. The disk image holds the notarized app; the image itself is not signed, since no identity on this Mac could sign it."
else
  SIGN_IDENTITY="$SIGN_IDENTITY" Scripts/build-app.sh
  make_zip
  if [[ -n "$NOTARY_PROFILE" ]]; then
    echo "Notarizing $ZIP_NAME…"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    make_zip # the staple changed the app, so the zip must be remade

    make_dmg
    echo "Notarizing $DMG_NAME…"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    SIGNED="Signed with $SIGN_IDENTITY and notarized."
  else
    make_dmg
    SIGNED="Not notarized: Gatekeeper will block a downloaded copy. XCODE_TEAM, or SIGN_IDENTITY with NOTARY_PROFILE, notarizes."
  fi
fi

# A person's Mac opens the image; make sure this one does, and that the app in it is whole.
verify_disk_image "$DMG" || exit 1

(cd dist && shasum -a 256 "$ZIP_NAME" "$DMG_NAME" > SHA256SUMS)

# This version's section of the changelog, as the release notes. A release has checked that
# there is one; a dry run packages without.
release_notes "$VERSION" CHANGELOG.md > "$NOTES"
if [[ ! -s "$NOTES" ]]; then
  rm -f "$NOTES"
  echo "CHANGELOG.md has no section for $VERSION yet, so no release notes were written."
fi

if [[ "$DRY_RUN" == 1 ]]; then
  echo "Built $ZIP, $DMG and dist/SHA256SUMS"
  echo "Dry run: ad hoc signed, to check the packaging. Nothing here is for publishing."
  exit 0
fi

echo "Built $ZIP, $DMG, dist/SHA256SUMS and $NOTES"
echo "$SIGNED"
echo "To publish, make a draft release pinned to the commit that was built, look it over, then publish the draft:"
echo "  gh release create v$VERSION $ZIP $DMG dist/SHA256SUMS --draft --target $COMMIT --title \"Resolute $VERSION\" --notes-file $NOTES"
echo "  gh release edit v$VERSION --draft=false"
