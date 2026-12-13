#!/usr/bin/env bash
# What CI checks on the app build-app.sh made, besides building and testing the package.
# Every check says what it expected and what it found.
#   Scripts/ci-checks.sh bundle             dist/Resolute.app: its seal, version and contents
#   Scripts/ci-checks.sh diagnostics        the app's command-line switches
#   Scripts/ci-checks.sh packages           what DRY_RUN=1 Scripts/release.sh left in dist/
#   Scripts/ci-checks.sh overrides          `resolute overrides`, there and back, as root in /Library
#   Scripts/ci-checks.sh launch             starts the app, waits until it listens, quits it
#   Scripts/ci-checks.sh gallery <folder>   renders the app's own scenes as PNG files
# `overrides` writes to /Library with sudo, and `launch` starts and quits Resolute: both run
# only on a GitHub-hosted runner, which is thrown away afterwards. With RESOLUTE_CI_ROOT set
# to a folder, `overrides` runs anywhere, without sudo, on a staged copy inside it.
set -euo pipefail
# shellcheck source=Scripts/lib.sh
source "$(dirname "$0")/lib.sh"
cd "$(dirname "$0")/.."

APP="dist/Resolute.app"
BINARY="$APP/Contents/MacOS/Resolute"
HELPER="$APP/Contents/Helpers/resolute"
CLI="dist/resolute"
BUNDLE_ID="com.omarhanafy.Resolute"
VERSION="$(sed -n 's/.*static let string = "\(.*\)".*/\1/p' Sources/ResoluteKit/Version.swift)"

fail() {
  echo "ci-checks: $1" >&2
  exit 1
}

# Fails unless $2 (what was expected) equals $3 (what was found); $1 says what was compared.
expect_equal() {
  [[ "$2" == "$3" ]] || fail "$1: expected '$2', found '$3'."
}

# Fails unless text $3 has the line or part $2 in it; $1 says where it was looked for.
expect_text() {
  grep -qF -- "$2" <<<"$3" || fail "$1: expected to read '$2', found: $3"
}

hosted_only() {
  [[ "${GITHUB_ACTIONS:-}" == "true" ]] || fail "'$1' $2, so it runs only on a GitHub-hosted runner."
}

need_app() {
  [[ -x "$BINARY" && -x "$HELPER" && -x "$CLI" ]] || fail "there is no built app in dist/. Run Scripts/build-app.sh first."
}

check_bundle() {
  need_app
  local details binary found
  codesign --verify --deep --strict "$APP" || fail "$APP does not pass codesign --verify --deep --strict."
  for binary in "$APP" "$HELPER"; do
    details="$(codesign --display --verbose=2 "$binary" 2>&1)"
    grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime[^)]*\)' <<<"$details" \
      || fail "$binary is not signed with the hardened runtime: $(grep '^CodeDirectory' <<<"$details" || true)"
  done
  # `details` is the command-line tool's here.
  expect_text "the command-line tool's signature" "Identifier=com.omarhanafy.Resolute.cli" "$details"
  cmp -s "$HELPER" "$CLI" || fail "$CLI is not the command-line tool in the app."

  expect_equal "the app's version" "$VERSION" "$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
  found="$(plutil -extract CFBundleVersion raw -o - "$APP/Contents/Info.plist")"
  [[ "$found" =~ ^[1-9][0-9]*$ ]] || fail "the app's build number: expected a whole number above 0, found '$found'."
  expect_equal "the app's bundle identifier" "$BUNDLE_ID" "$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")"
  # The oldest macOS the Info.plist promises is the one the programs were built for.
  found="$(plutil -extract LSMinimumSystemVersion raw -o - "$APP/Contents/Info.plist")"
  for binary in "$BINARY" "$HELPER"; do
    expect_equal "the oldest macOS of $binary" "$found" "$(vtool -show-build "$binary" | awk '/minos/ { print $2; exit }')"
  done

  [[ -s "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" ]] \
    || fail "the app has no Metadata.appintents/extract.actionsdata, so Shortcuts would find no actions."
  [[ -s "$APP/Contents/Resources/Metadata.appintents/version.json" ]] || fail "the app has no Metadata.appintents/version.json."
  [[ -s "$APP/Contents/Resources/AppIcon.icns" ]] || fail "the app has no icon."
  [[ -s "$APP/Contents/Resources/LICENSE.txt" && -s "$APP/Contents/Resources/ThirdPartyLicenses/swift-argument-parser.txt" ]] \
    || fail "the app is missing a license file."
  expect_equal "the version the command-line tool prints" "$VERSION" "$("$HELPER" --version)"
  echo "The bundle is sealed, signed with the hardened runtime and complete: version $VERSION."
}

check_diagnostics() {
  need_app
  local output scenes status=0
  expect_equal "what the app prints for --version" "$VERSION" "$("$BINARY" --version)"
  output="$("$BINARY" --dump-menu)" || fail "--dump-menu failed with status $?."
  expect_text "the menu --dump-menu prints" "Quit Resolute" "$output"
  output="$("$BINARY" --list-gallery)" || fail "--list-gallery failed with status $?."
  [[ -n "$output" ]] || fail "--list-gallery listed no scenes."
  scenes="$(wc -l <<<"$output" | tr -d ' ')"
  # A switch the app doesn't know must not start the menu-bar app.
  output="$("$BINARY" --no-such-switch 2>&1)" || status=$?
  expect_equal "the exit status for a switch the app doesn't know" 64 "$status"
  expect_text "what the app says about a switch it doesn't know" "usage: Resolute" "$output"
  echo "The app's switches answer: --version, --dump-menu, --list-gallery ($scenes scenes), and the usage for one it doesn't know."
}

check_packages() {
  local zip="dist/Resolute-$VERSION.zip" dmg="dist/Resolute-$VERSION.dmg" unpacked
  [[ -s "$zip" ]] || fail "there is no $zip. Run DRY_RUN=1 Scripts/release.sh first."
  [[ -s "$dmg" ]] || fail "there is no $dmg."
  [[ -s dist/SHA256SUMS ]] || fail "there is no dist/SHA256SUMS."
  expect_equal "the files dist/SHA256SUMS lists" "Resolute-$VERSION.zip Resolute-$VERSION.dmg" "$(awk '{ print $2 }' dist/SHA256SUMS | paste -sd ' ' -)"
  (cd dist && shasum -a 256 -c SHA256SUMS >/dev/null) || fail "dist/SHA256SUMS does not match the archives."
  unpacked="$(mktemp -d "${TMPDIR:-/tmp}/resolute-zip.XXXXXX")"
  ditto -x -k "$zip" "$unpacked" || fail "$zip could not be unpacked."
  codesign --verify --deep --strict "$unpacked/Resolute.app" \
    || fail "the app in $zip does not pass codesign --verify --deep --strict."
  expect_equal "the version of the app in $zip" "$VERSION" "$("$unpacked/Resolute.app/Contents/MacOS/Resolute" --version)"
  rm -rf "$unpacked"
  verify_disk_image "$dmg" || fail "$dmg is not a disk image a person can install from."
  echo "The ZIP unpacks to a sealed app, the disk image opens with the app and the Applications link, and the checksums match."
}

# The override of a display nobody has, so that no real display's file is ever touched.
VENDOR=ffff
PRODUCT=fffe
DISPLAY_KEY=(--vendor "$VENDOR" --product "$PRODUCT")
# Where the staged copy is; empty for the real /Library, as root.
OVERRIDES_ROOT=""
OVERRIDE_FILE=""
OVERRIDE_BACKUPS=""

resolute_overrides() {
  if [[ -n "$OVERRIDES_ROOT" ]]; then
    "$CLI" overrides "$@" --root "$OVERRIDES_ROOT"
  else
    sudo "$CLI" overrides "$@"
  fi
}

override_entries() {
  resolute_overrides show "${DISPLAY_KEY[@]}" --json | plutil -extract entries raw -o - -
}

override_backups() {
  find "$OVERRIDE_BACKUPS" -type f -name "DisplayProductID-$PRODUCT-*.plist" 2>/dev/null | wc -l | tr -d ' '
}

check_overrides() {
  local output status=0
  if [[ -n "${RESOLUTE_CI_ROOT:-}" ]]; then
    OVERRIDES_ROOT="$(absolute_dir "$RESOLUTE_CI_ROOT")"
    OVERRIDE_FILE="$OVERRIDES_ROOT/Overrides/DisplayVendorID-$VENDOR/DisplayProductID-$PRODUCT"
    OVERRIDE_BACKUPS="$OVERRIDES_ROOT/Backups/DisplayVendorID-$VENDOR"
  else
    hosted_only overrides "writes to /Library as root"
    OVERRIDE_FILE="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-$VENDOR/DisplayProductID-$PRODUCT"
    OVERRIDE_BACKUPS="/Library/Application Support/Resolute/Backups/DisplayVendorID-$VENDOR"
  fi
  need_app
  local file="$OVERRIDE_FILE" backups="$OVERRIDE_BACKUPS"
  [[ ! -e "$(dirname "$file")" && ! -e "$backups" ]] \
    || fail "$(dirname "$file") or $backups is already there, and this check only ever touches files it made."

  expect_text "show, before anything is written" "no override yet" "$(resolute_overrides show "${DISPLAY_KEY[@]}")"
  if [[ -z "$OVERRIDES_ROOT" ]]; then
    # Without sudo nothing may be written, and the command has to say what it needs.
    output="$("$CLI" overrides add 1600x900 "${DISPLAY_KEY[@]}" 2>&1)" || status=$?
    [[ "$status" != 0 ]] || fail "add without sudo: expected it to fail, but it succeeded: $output"
    expect_text "add without sudo" "administrator rights" "$output"
    [[ ! -e "$file" ]] || fail "add without sudo wrote $file."
  fi

  output="$(resolute_overrides add 1600x900 "${DISPLAY_KEY[@]}")"
  expect_text "add" "Saved $file" "$output"
  [[ -f "$file" ]] || fail "add: expected $file, and it is not there."
  plutil -lint "$file" >/dev/null || fail "add: $file is not a property list."
  if [[ -z "$OVERRIDES_ROOT" ]]; then
    expect_equal "the owner and permissions of $file" "root 644" "$(stat -f '%Su %Lp' "$file")"
  fi
  expect_equal "the entries after add (the HiDPI one and its 1× partner)" 2 "$(override_entries)"
  expect_equal "the backups after the first add" 0 "$(override_backups)"
  expect_text "list" "vendor $VENDOR, product $PRODUCT, not connected, installed" "$(resolute_overrides list)"

  # Backups are named to the second; a pause before each change keeps "the newest" one answer.
  sleep 1
  resolute_overrides add 1280x720 "${DISPLAY_KEY[@]}" >/dev/null
  expect_equal "the entries after a second add" 4 "$(override_entries)"
  expect_equal "the backups after a second add" 1 "$(override_backups)"
  expect_text "backups" "DisplayProductID-$PRODUCT-" "$(resolute_overrides backups "${DISPLAY_KEY[@]}")"

  sleep 1
  expect_text "remove" "Removed 1280 × 720 HiDPI" "$(resolute_overrides remove 1280x720 "${DISPLAY_KEY[@]}")"
  expect_equal "the entries after remove (its 1× partner stays)" 3 "$(override_entries)"
  expect_equal "the backups after remove" 2 "$(override_backups)"

  sleep 1
  expect_text "reset" "Removed the override" "$(resolute_overrides reset "${DISPLAY_KEY[@]}")"
  [[ ! -e "$file" ]] || fail "reset: $file is still there."
  expect_equal "the backups after reset" 3 "$(override_backups)"

  sleep 1
  expect_text "restore" "Restored DisplayProductID-$PRODUCT-" "$(resolute_overrides restore 1 "${DISPLAY_KEY[@]}")"
  expect_equal "the entries after restore (what reset removed)" 3 "$(override_entries)"
  expect_equal "the backups after restore" 3 "$(override_backups)"

  expect_text "prune" "Removed 2 backups" "$(resolute_overrides prune --keep 1 "${DISPLAY_KEY[@]}")"
  expect_equal "the backups after prune --keep 1" 1 "$(override_backups)"

  # Leave nothing behind: neither the override nor its backups, nor their emptied folders.
  sleep 1
  resolute_overrides reset "${DISPLAY_KEY[@]}" >/dev/null
  resolute_overrides prune --keep 0 "${DISPLAY_KEY[@]}" >/dev/null
  [[ ! -e "$(dirname "$file")" ]] || fail "after the last reset, $(dirname "$file") is still there."
  [[ ! -e "$backups" ]] || fail "after prune --keep 0, $backups is still there."
  expect_text "list, at the end" "No overrides in" "$(resolute_overrides list)"
  echo "resolute overrides went there and back for vendor $VENDOR, product $PRODUCT: add, list, show, backups, remove, reset, restore and prune."
}

# How long the app gets to start listening, and to quit, in seconds. Hosted runners are slow.
: "${RESOLUTE_CI_LAUNCH_TIMEOUT:=120}"

check_launch() {
  hosted_only launch "starts Resolute and quits whichever Resolute is running"
  need_app
  local socket="$HOME/Library/Application Support/Resolute/agent.sock" waited=0 output
  ! app_is_running || fail "Resolute is already running here; this check starts and quits its own."
  [[ ! -e "$socket" ]] || fail "$socket is there before the app was started."

  open "$APP" || fail "open $APP failed."
  # The app listens for the command-line tool once it has finished launching.
  until [[ -S "$socket" ]]; do
    (( waited < RESOLUTE_CI_LAUNCH_TIMEOUT )) || {
      pkill -x Resolute 2>/dev/null || true
      fail "the app did not start listening at $socket within $RESOLUTE_CI_LAUNCH_TIMEOUT seconds. Running: $(pgrep -lf Resolute || echo nothing)"
    }
    sleep 1
    waited=$((waited + 1))
  done
  app_is_running || fail "the app's socket is there, but macOS does not report $BUNDLE_ID as running."
  output="$("$CLI" doctor)" || {
    pkill -x Resolute 2>/dev/null || true
    fail "resolute doctor failed while the app was running."
  }
  expect_text "resolute doctor, with the app running" "Resolute $VERSION" "$output"

  # The way install.sh and uninstall.sh ask it to quit.
  RESOLUTE_QUIT_TIMEOUT="$RESOLUTE_CI_LAUNCH_TIMEOUT"
  if ! quit_and_wait; then
    output="$(pgrep -lf Resolute || echo nothing)"
    pkill -x Resolute 2>/dev/null || true
    fail "the app was still running $RESOLUTE_CI_LAUNCH_TIMEOUT seconds after it was asked to quit. Running: $output"
  fi
  waited=0
  while [[ -e "$socket" ]]; do
    (( waited < 30 )) || fail "the app quit and left $socket behind."
    sleep 1
    waited=$((waited + 1))
  done
  echo "The app started and listened, resolute doctor ran beside it, and it quit when asked and removed its socket."
}

check_gallery() {
  need_app
  local folder="${1:-}" scenes families expected found empty
  [[ -n "$folder" ]] || fail "gallery takes the folder to render into."
  # The app's own scenes, in both appearances. The design-system catalog (ds.*) repeats
  # their parts three hundred times over, which is more than a CI run should wait for.
  scenes="$("$BINARY" --list-gallery | awk '{ print $1 }' | grep -v '^ds\.')"
  families="$(cut -d. -f1 <<<"$scenes" | sort -u | paste -sd, -)"
  expected=$(( $(wc -l <<<"$scenes") * 2 ))
  rm -rf "$folder"
  "$BINARY" --render-gallery "$folder" --only "$families" --appearance both \
    || fail "--render-gallery failed. Capturing needs the Screen Recording permission for whatever runs this."
  found="$(find "$folder" -type f -name '*.png' | wc -l | tr -d ' ')"
  expect_equal "the PNG files rendered for $families" "$expected" "$found"
  empty="$(find "$folder" -type f -name '*.png' -size -2 | head -n 3)"
  [[ -z "$empty" ]] || fail "these renders are empty: $empty"
  echo "Rendered $found PNG files into $folder."
}

case "${1:-}" in
  bundle) check_bundle ;;
  diagnostics) check_diagnostics ;;
  packages) check_packages ;;
  overrides) check_overrides ;;
  launch) check_launch ;;
  gallery) check_gallery "${2:-}" ;;
  *)
    echo "usage: Scripts/ci-checks.sh bundle | diagnostics | packages | overrides | launch | gallery <folder>" >&2
    exit 64
    ;;
esac
