#!/usr/bin/env bash
# Removes Resolute.app, its command-line link and its preferences.
# Override files and their backups are left in place, and so are the person's presets and
# History (see README.md).
set -euo pipefail
# shellcheck source=Scripts/lib.sh
source "$(dirname "$0")/lib.sh"

APP_DIR="$(absolute_dir "${RESOLUTE_APP_DIR:-/Applications}")"
BIN_DIR="$(absolute_dir "${RESOLUTE_BIN_DIR:-/usr/local/bin}")"
BUNDLE_ID="${RESOLUTE_BUNDLE_ID:-com.omarhanafy.Resolute}"
APP_PATH="$APP_DIR/Resolute.app"

# The old process may still be exiting, or may be asking about unsaved custom
# resolutions; either way, deleting the bundle under it would be unsafe. Nothing is
# changed until it has quit.
if ! quit_and_wait; then
  echo "Resolute is still running (it may be asking about unsaved custom resolutions)." >&2
  echo "Quit it and run this script again." >&2
  exit 1
fi

# Turn off Launch at Login while the app is still there to do it.
if [[ -d "$APP_PATH" ]]; then
  unregister_login_item "$APP_PATH"
fi

rm -rf "$APP_PATH"
# Only this installation's link goes; one from an earlier install may spell the same place
# with a doubled slash.
if [[ -L "$BIN_DIR/resolute" && "$(absolute_dir "$(readlink "$BIN_DIR/resolute")" "$BIN_DIR")" == "$APP_PATH/Contents/Helpers/resolute" ]]; then
  rm -f "$BIN_DIR/resolute" 2>/dev/null || echo "Remove the command-line link with: sudo rm \"$BIN_DIR/resolute\""
fi
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
echo "Removed Resolute."
echo "Custom resolution overrides in /Library/Displays and backups in /Library/Application Support/Resolute are untouched."
# What the person made stays as well: presets, and History, which names the apps and agents
# that changed a display.
SUPPORT="${HOME:-}/Library/Application Support/Resolute"
if [[ -n "${HOME:-}" && -d "$SUPPORT" ]]; then
  echo "Your presets and History in $SUPPORT are untouched too. To remove them: rm -rf \"$SUPPORT\""
fi
