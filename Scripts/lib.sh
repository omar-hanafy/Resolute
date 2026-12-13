#!/usr/bin/env bash
# Shared functions for the scripts beside it. Callers set BUNDLE_ID and source this file
# before calling quit_and_wait.

# How long to wait for the app to quit, and how often to check, in seconds; and how long
# the app gets to turn Launch at Login off. Overridable so tests don't wait them out.
: "${RESOLUTE_QUIT_TIMEOUT:=10}"
: "${RESOLUTE_QUIT_POLL_INTERVAL:=1}"
: "${RESOLUTE_UNREGISTER_TIMEOUT:=5}"

# True when the app identified by BUNDLE_ID is running.
app_is_running() {
  [[ "$(osascript -e "application id \"$BUNDLE_ID\" is running" 2>/dev/null)" == "true" ]]
}

# Turns off Launch at Login through the app at $1, if it is a build that knows how, and
# says how to do it by hand when that fails. Never fails itself.
unregister_login_item() {
  local app="$1" version output pid status=0 waited=0
  local by_hand="Turn it off in System Settings > General > Login Items."
  # Older plutil versions write errors to stdout; only trust a successful extraction.
  if ! version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist" 2>/dev/null)"; then
    version=""
  fi
  case "$version" in
    # These builds start the whole menu-bar app for a flag they don't know.
    "" | 0.0.* | 0.1.*)
      echo "If you turned on Launch at Login, turn it off in System Settings > General > Login Items."
      return 0
      ;;
  esac
  output="$(mktemp)"
  # A build that still starts the app instead (a 0.2 development build from before the
  # flag) gets a few seconds and is then stopped.
  "$app/Contents/MacOS/Resolute" --unregister-login-item >"$output" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null && (( waited < RESOLUTE_UNREGISTER_TIMEOUT * 10 )); do
    sleep 0.1
    waited=$((waited + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    echo "Could not turn off Launch at Login: the app did not answer."
    echo "$by_hand"
  else
    wait "$pid" || status=$?
    if (( status != 0 )); then
      echo "Could not turn off Launch at Login: $(tr '\n' ' ' < "$output" | sed 's/ *$//')"
      echo "$by_hand"
    fi
  fi
  rm -f "$output"
  return 0
}

# Prints directory $1 as an absolute path with no trailing or doubled slash; a relative one
# counts from $2 (the current directory when left out). Nothing is resolved, so the
# command-line link install.sh makes reads the same to uninstall.sh however the folder was
# typed and wherever either script was run from.
absolute_dir() {
  # Named, so that no slash has to be escaped inside the substitutions below.
  local path="$1" base="${2:-$PWD}" slash=/ doubled=// here=/./
  [[ "$path" == /* ]] || path="$base/$path"
  while [[ "$path" == *"$here"* ]]; do path="${path//$here/$slash}"; done
  while [[ "$path" == *"$doubled"* ]]; do path="${path//$doubled/$slash}"; done
  while [[ "$path" == */. ]]; do path="${path%/.}"; done
  while [[ "$path" != / && "$path" == */ ]]; do path="${path%/}"; done
  printf '%s\n' "${path:-/}"
}

# Asks the app to quit and waits for it to exit, up to RESOLUTE_QUIT_TIMEOUT seconds.
# Succeeds at once if the app was not running. Fails if it is still running at the
# deadline (for example because it is asking about unsaved changes); the caller decides
# what to do about that.
quit_and_wait() {
  app_is_running || return 0
  echo "Waiting for Resolute to quit…"
  # Sent without waiting for the answer: the app may be asking about unsaved custom
  # resolutions, and osascript would otherwise wait up to two minutes before the timed
  # wait below even starts.
  osascript -e "if application id \"$BUNDLE_ID\" is running then" -e "ignoring application responses" \
    -e "tell application id \"$BUNDLE_ID\" to quit" -e "end ignoring" -e "end if" >/dev/null 2>&1 || true

  local deadline
  deadline=$(( $(date +%s) + RESOLUTE_QUIT_TIMEOUT ))
  while app_is_running; do
    (( $(date +%s) < deadline )) || return 1
    sleep "$RESOLUTE_QUIT_POLL_INTERVAL"
  done
  return 0
}

# Prints the CHANGELOG section for version $1 from file $2, without its heading or the
# blank lines around it. Prints nothing when the file has no such section.
release_notes() {
  awk -v heading="## $1" '
    $0 == heading || index($0, heading " ") == 1 { found = 1; next }
    found && /^## / { exit }
    found { lines[++count] = $0 }
    END {
      first = 1
      while (first <= count && lines[first] == "") first++
      last = count
      while (last >= first && lines[last] == "") last--
      for (i = first; i <= last; i++) print lines[i]
    }
  ' "$2"
}

# Prints the build number of the checkout in the current directory: the number of its
# commits. Fails where they can't be counted: in a shallow clone, as CI checks out, and
# outside a git checkout of its own, as in a source archive.
build_number() {
  local top
  top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  [[ -n "$top" && "$top" -ef "$PWD" ]] || return 1
  [[ "$(git rev-parse --is-shallow-repository 2>/dev/null)" == "false" ]] || return 1
  git rev-list --count HEAD 2>/dev/null
}

# Says on stderr everything that keeps the checkout in the current directory from being
# released as version $1 with notes from changelog $2, and fails when there is anything. A
# release is found again through its tag, so it comes from one commit that is already on the
# remote, with nothing in the build that the commit does not hold; its build number is the
# number of commits, which only a full clone can count.
check_release_ready() {
  local version="$1" changelog="$2" problems=() top changed untracked commit tagged problem
  top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  if [[ -z "$top" || ! "$top" -ef "$PWD" ]]; then
    echo "Can't release $version: this folder is not a git checkout, and the release's tag has to name the commit it was built from." >&2
    return 1
  fi
  if [[ "$(git rev-parse --is-shallow-repository)" != "false" ]]; then
    problems+=("this is a shallow clone, so the build number, the number of commits, would be wrong. Run: git fetch --unshallow")
  fi
  changed="$(git status --porcelain --untracked-files=no)"
  if [[ -n "$changed" ]]; then
    problems+=("these files have changes that are not committed, so no commit holds what would be built:"$'\n'"$changed")
  fi
  # SwiftPM compiles whatever is under Sources, in git or not. Other new files stay out of the app.
  untracked="$(git ls-files --others --exclude-standard -- Sources)"
  if [[ -n "$untracked" ]]; then
    problems+=("these files under Sources are not in git but would be built in:"$'\n'"$untracked")
  fi
  commit="$(git rev-parse HEAD)"
  if [[ -z "$(git branch --remotes --contains "$commit" 2>/dev/null)" ]]; then
    problems+=("commit ${commit:0:7} is not on any remote branch. Push it first, so the release's tag can name it.")
  fi
  if tagged="$(git rev-parse --quiet --verify "refs/tags/v$version^{commit}")" && [[ "$tagged" != "$commit" ]]; then
    problems+=("the tag v$version already names another commit (${tagged:0:7}), and a release's tag can't be moved.")
  fi
  if [[ -z "$(release_notes "$version" "$changelog")" ]]; then
    problems+=("$changelog has no notes for it. Give the version its own section, headed \"## $version — <date>\"; notes under \"## Unreleased\" are not published.")
  fi
  (( ${#problems[@]} == 0 )) && return 0
  for problem in "${problems[@]}"; do echo "Can't release $version: $problem" >&2; done
  return 1
}

# Writes the Info.plist of the archive at $1 for team $2, from the app already inside it
# (Products/Applications/Resolute.app). With it, Xcode treats a folder made by hand as an
# archive of its own, which `xcodebuild -exportArchive` can sign and send to Apple.
write_archive_info() {
  local archive="$1" team="$2" app plist arch
  app="$archive/Products/Applications/Resolute.app"
  plist="$archive/Info.plist"
  rm -f "$plist"
  plutil -create xml1 "$plist"
  plutil -insert ApplicationProperties -dictionary "$plist"
  plutil -insert ApplicationProperties.ApplicationPath -string "Applications/Resolute.app" "$plist"
  plutil -insert ApplicationProperties.Architectures -array "$plist"
  for arch in $(lipo -archs "$app/Contents/MacOS/Resolute"); do
    plutil -insert ApplicationProperties.Architectures -string "$arch" -append "$plist"
  done
  plutil -insert ApplicationProperties.CFBundleIdentifier \
    -string "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" "$plist"
  plutil -insert ApplicationProperties.CFBundleShortVersionString \
    -string "$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")" "$plist"
  plutil -insert ApplicationProperties.CFBundleVersion \
    -string "$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")" "$plist"
  # What the app is signed with as it goes in: ad hoc. The export signs it for the team.
  plutil -insert ApplicationProperties.SigningIdentity -string "-" "$plist"
  plutil -insert ApplicationProperties.Team -string "$team" "$plist"
  plutil -insert ArchiveVersion -integer 2 "$plist"
  plutil -insert CreationDate -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$plist"
  plutil -insert Name -string Resolute "$plist"
  plutil -insert SchemeName -string Resolute "$plist"
  plutil -lint "$plist" >/dev/null
}

# Writes the options `xcodebuild -exportArchive` needs at $1 to sign with team $2's Developer
# ID certificate, which Xcode keeps in the team's account, and to send the app to Apple's
# notary service.
write_export_options() {
  local plist="$1" team="$2"
  rm -f "$plist"
  plutil -create xml1 "$plist"
  plutil -insert method -string developer-id "$plist"
  plutil -insert destination -string upload "$plist"
  plutil -insert teamID -string "$team" "$plist"
  plutil -insert signingStyle -string automatic "$plist"
}

# How long to wait for Apple to notarize an upload, and how often to ask, in seconds.
: "${RESOLUTE_NOTARY_TIMEOUT:=1800}"
: "${RESOLUTE_NOTARY_POLL_INTERVAL:=30}"

# Waits for Apple to finish notarizing the upload recorded in the archive at $1, then has
# Xcode write the stapled app into folder $2; what xcodebuild says goes to log $3. Fails at
# once when Apple turned the app down, and after RESOLUTE_NOTARY_TIMEOUT seconds when it has
# not answered; the upload stays recorded in the archive, so the wait can be taken up again.
fetch_notarized_app() {
  local archive="$1" destination="$2" log="$3" deadline verdict status
  deadline=$(( $(date +%s) + RESOLUTE_NOTARY_TIMEOUT ))
  while true; do
    rm -rf "$destination"
    if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$destination" >"$log" 2>&1 \
      && [[ -d "$destination/Resolute.app" ]]; then
      return 0
    fi
    # Xcode keeps Apple's verdict in the archive once there is one.
    for verdict in "$archive"/Submissions/*/notarization-log.json; do
      [[ -f "$verdict" ]] || continue
      status="$(plutil -extract status raw -o - "$verdict" 2>/dev/null || true)"
      if [[ -n "$status" && "$status" != "Accepted" ]]; then
        echo "Apple did not notarize the app: $status. Its reasons are in $verdict" >&2
        return 1
      fi
    done
    if (( $(date +%s) >= deadline )); then
      echo "Apple has not finished notarizing after $RESOLUTE_NOTARY_TIMEOUT seconds. The last answer:" >&2
      tail -n 5 "$log" >&2 || true
      return 2
    fi
    echo "  Not notarized yet; asking again in $RESOLUTE_NOTARY_POLL_INTERVAL seconds."
    sleep "$RESOLUTE_NOTARY_POLL_INTERVAL"
  done
}

# Fails, saying every miss on stderr, unless the app at $1 is what a release signed for team
# $2 has to be: sealed, both programs signed with the team's Developer ID certificate and the
# hardened runtime, the command-line tool under its own identifier, Apple's ticket stapled
# on, and accepted by Gatekeeper as notarized.
verify_notarized_app() {
  local app="$1" team="$2" helper="$1/Contents/Helpers/resolute" misses=() binary details output miss
  if ! output="$(codesign --verify --deep --strict "$app" 2>&1)"; then
    misses+=("$app does not pass codesign --verify --deep --strict: $output")
  fi
  for binary in "$app" "$helper"; do
    details="$(codesign --display --verbose=2 "$binary" 2>&1 || true)"
    grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime[^)]*\)' <<<"$details" \
      || misses+=("$binary is not signed with the hardened runtime.")
    grep -q '^Authority=Developer ID Application: ' <<<"$details" \
      || misses+=("$binary is not signed with a Developer ID Application certificate.")
    grep -qx "TeamIdentifier=$team" <<<"$details" || misses+=("$binary is not signed for team $team.")
  done
  # `details` is the command-line tool's here.
  grep -qx 'Identifier=com.omarhanafy.Resolute.cli' <<<"$details" \
    || misses+=("$helper is not signed as com.omarhanafy.Resolute.cli.")
  if ! output="$(xcrun stapler validate "$app" 2>&1)"; then
    misses+=("$app has no valid notarization ticket stapled to it: $output")
  fi
  output="$(spctl --assess --type execute -vv "$app" 2>&1 || true)"
  grep -q 'source=Notarized Developer ID' <<<"$output" \
    || misses+=("Gatekeeper does not accept $app as notarized: $output")
  (( ${#misses[@]} == 0 )) && return 0
  for miss in "${misses[@]}"; do echo "Not ready to distribute: $miss" >&2; done
  return 1
}

# True when this macOS has a `diskutil image` that takes what is asked of it here. It takes
# over from hdiutil's create and attach verbs, which macOS 27 says are deprecated each time
# they run. macOS 15 has the verbs too, but its `create from` cannot name the volume, so
# there hdiutil still makes and opens the image.
has_diskutil_image() {
  local create attach
  create="$(diskutil image create from --help 2>&1)" || return 1
  attach="$(diskutil image attach --help 2>&1)" || return 1
  [[ "$create" == *"--volumeName"* && "$create" == *"--format"* ]] || return 1
  [[ "$attach" == *"--readOnly"* && "$attach" == *"--nobrowse"* && "$attach" == *"--mountPoint"* ]]
}

# Makes the compressed, read-only disk image $3 from folder $2, with $1 as its volume's name.
create_disk_image() {
  local name="$1" folder="$2" image="$3"
  rm -f "$image"
  if has_diskutil_image; then
    diskutil image create from --format UDZO --volumeName "$name" "$folder" "$image"
  else
    hdiutil create -volname "$name" -srcfolder "$folder" -format UDZO -ov "$image"
  fi
}

# Opens the disk image $1 the way a person's Mac will, read-only and out of the Finder's
# sight, and fails, saying why on stderr, unless it holds a sealed Resolute.app and the link
# to Applications to drag it onto.
# Opens the disk image at $1 read-only at the folder $2. An image made a moment ago may still
# be busy ("Resource temporarily unavailable"), so a refusal is tried again a few times.
attach_disk_image() {
  local image="$1" mount="$2" attempt
  for attempt in 1 2 3 4 5; do
    if has_diskutil_image; then
      diskutil image attach --readOnly --nobrowse --mountPoint "$mount" "$image" >/dev/null && return 0
    else
      hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image" >/dev/null && return 0
    fi
    (( attempt == 5 )) || sleep 2
  done
  return 1
}

verify_disk_image() {
  local image="$1" mount status=0
  mount="$(mktemp -d "${TMPDIR:-/tmp}/resolute-image.XXXXXX")"
  attach_disk_image "$image" "$mount" || status=$?
  if (( status != 0 )); then
    echo "$image could not be opened." >&2
    rmdir "$mount" 2>/dev/null || true
    return 1
  fi
  if [[ ! -f "$mount/Resolute.app/Contents/Info.plist" ]]; then
    echo "$image has no Resolute.app in it." >&2
    status=1
  elif ! codesign --verify --deep --strict "$mount/Resolute.app"; then
    echo "The Resolute.app in $image does not pass codesign --verify --deep --strict." >&2
    status=1
  fi
  if [[ "$(readlink "$mount/Applications" 2>/dev/null)" != /Applications ]]; then
    echo "$image has no link to /Applications in it." >&2
    status=1
  fi
  if has_diskutil_image; then
    diskutil eject "$mount" >/dev/null || status=1
  else
    hdiutil detach "$mount" >/dev/null || status=1
  fi
  rmdir "$mount" 2>/dev/null || true
  return "$status"
}
