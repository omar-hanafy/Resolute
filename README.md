# Resolute

Choose the resolutions and refresh rates your Mac exposes from the menu bar, including validated modes System Settings hides.

Resolute is a Swift menu-bar app and command-line tool inspired by [RDM](https://github.com/avibrazil/RDM), with mode validation, refresh-rate selection and recoverable hidden-mode trials.

**Status: 0.4.0, for Apple silicon.** Resolute changes display settings, and not every Mac, monitor and macOS version it supports has been tried. macOS 14 is the oldest version it is built for and has not been run. See [what has been validated and what remains](docs/production-readiness.md).

## What it does

- **A menu bar panel.** One card per display with its picture, five sizes from Larger Text to More Space that switch in one click, and its refresh rates; All Resolutions lists every mode, with HiDPI and 1× tabs and, on request, modes macOS hides.
- **Recoverable hidden-mode trials.** A hidden mode is tried for the session on its own display, with Keep and Revert and a countdown (15 seconds by default); Revert is the default and doing nothing reverts. A kept hidden mode lasts until you log out. If the display goes dark, Resolute waits for it and puts the previous mode back.
- **Presets** for every display and mirroring, from the panel, a keyboard shortcut, the Dock, Shortcuts or `resolute preset`.
- **Shortcuts, Siri and Spotlight actions:** Apply Preset, Set Resolution, Set Refresh Rate, Mirror Displays, Get Displays and Open Resolute. They switch to listed modes only, since nobody may be watching the display.
- **History with Undo.** Every switch from the app and the command line, kept for 7 days with who asked for it.
- **Agents can ask, people keep.** `resolute set --allow-hidden` from an agent shows the Keep/Revert dialog on the display, naming the agent; only a person can keep the mode.
- **The window:** a page per display (Resolution, Custom Resolutions, Picture & Name), displays that are not connected, Presets, History and Settings.
- **Custom HiDPI resolutions, pictures and names** through display override files, like RDM's editor, with backups you can restore.
- **Sharp Scaling** adds Retina-style sizes to standard 1080p and 1440p monitors.
- **A command-line tool,** `resolute`, for scripts and agents, with [JSON output](docs/json.md) and a `resolute doctor` report for bug reports.

## Requirements

- macOS 14 Sonoma or later. **Apple silicon is the primary target** for development, default builds and CI. Intel compilation remains optional compatibility work and has not been run on Intel hardware.
- Resolute 0.4.0 has been run and tested on macOS 27, and its automated tests run in CI on macOS 15 and macOS 26 as well. **macOS 14 has not been run:** the app is compiled for it, but no hosted runner or local virtual machine for macOS 14 was available.
- To build: Xcode 16 or later (the package needs Swift 6.0). CI builds, tests and packages the app with Xcode 16.0, 26.6 and 27.0.

## Download

Download the DMG or the ZIP for Apple silicon from the [releases page](https://github.com/omar-hanafy/Resolute/releases). Open the DMG and drag Resolute to Applications, or extract the ZIP and move the app there, then open it. Each release includes `SHA256SUMS` to verify the archives.

From 0.4.0 on, the app is signed with a Developer ID certificate and notarized by Apple, so macOS opens it like any other downloaded app. The disk image itself is not signed; the app inside it is. 0.3.0 beta 1 was ad hoc signed and not notarized, and macOS may refuse to open a downloaded copy of it.

Resolute changes display settings. Read [Recovery and limitations](#recovery-and-limitations) and [what has been validated](docs/production-readiness.md) first.

## Build and install from source

Install Xcode and select its command-line tools before building. `swift --version` should report Swift 6.0 or later.

```sh
git clone https://github.com/omar-hanafy/Resolute.git
cd Resolute
make install
```

`make install` builds `dist/Resolute.app` (Apple silicon, signed ad hoc), stages the complete copy before replacing the installed app in `/Applications`, links the `resolute` command into `/usr/local/bin` when that folder is writable, and opens the app. An unrelated command or link is preserved. `make app` only builds; the results are in `dist/`. `UNIVERSAL=1 make app` optionally includes Intel.

The source build uses an **ad hoc signature for local use**, with the hardened runtime as a release has. It is not Developer ID signed or notarized. A shallow clone or a source archive builds as build 1, since the build number counts commits. If `/Applications` is not writable, build with `make app` and run `open dist/Resolute.app`; the CLI is available as `dist/resolute`. A per-user installation is also possible with `RESOLUTE_APP_DIR="$HOME/Applications" RESOLUTE_BIN_DIR="$HOME/.local/bin" make install` (create the CLI directory and add it to `PATH` first). Use the same directory settings when uninstalling.

Maintainers run `make release` to produce the ZIP and DMG, `SHA256SUMS` and release notes in `dist/`. It is a real release: it stops before building unless `CHANGELOG.md` has a section for the version and the checkout is a full clone with everything committed and pushed, and it ends by printing the `gh release create … --draft --target <commit>` command for a draft pinned to the commit it built. It publishes nothing itself. `XCODE_TEAM=<team id> make release` signs with the team's Developer ID certificate and has Apple notarize the app, both through the account signed in to Xcode; this is how 0.4.0 is made. If Apple takes longer than the wait, `RESUME=1` with the same team takes it up again without building or uploading anew. `SIGN_IDENTITY` with `NOTARY_PROFILE` (an identity in the keychain and `notarytool`) is the other route; it has not been run. `make package` (`DRY_RUN=1 Scripts/release.sh`) only packages an ad hoc build to check the packaging, as CI does.

If you used RDM, quit it and remove it from System Settings › General › Login Items. Resolute reads the override files RDM wrote.

## Uninstall

From a source checkout, run `make uninstall`. It quits the app, turns off Launch at Login, then removes the app, its preferences and its command-line link. (An app older than 0.2 can't turn Launch at Login off for it, so the script says where to do that.)

Without the source: turn off Launch at Login in Settings › General, choose Uninstall… for the `resolute` command in Settings › Command Line & Agents, choose Quit Resolute in the panel, and move Resolute from Applications to the Trash. `defaults delete com.omarhanafy.Resolute` removes its preferences.

Either way, these stay until you remove them:

- `~/Library/Application Support/Resolute`: your presets, History (which names the agents and terminal apps that changed a display) and the socket `resolute` uses to reach the app. Delete the folder to remove them.
- Custom display overrides in `/Library/Displays/Contents/Resources/Overrides`, and their backups in `/Library/Application Support/Resolute/Backups`. Uninstalling does not undo an override: restore or remove overrides first if you want to undo them (`resolute overrides list` shows which exist). `sudo rm -r "/Library/Application Support/Resolute"` deletes the backups.
- `~/.claude/skills/resolute`, if you installed the Claude Code skill from Settings.

## The menu bar panel

Click the display icon in the menu bar, or press ⌃⌥R from anywhere (Settings › General changes the shortcut). Each display has a card, the one with the menu bar first; mirrored displays share one.

- **Larger Text ↔ More Space**: five HiDPI sizes that match the display's shape, switched in one click. A standard (non-Retina) display offers its resolutions in a pop-up instead, and Sharp Scaling when it can have it.
- **All Resolutions** lists every mode. **HiDPI** resolutions use a larger render buffer for readable text; **Low Resolution (1×)** modes draw one pixel per point, which on a Retina display is how you get the panel's full native resolution. **Default** marks macOS's default mode and **Native** the panel's native size.
- **Show Hidden Modes** lists modes macOS doesn't. Each is tried for the trial length first and switches back unless you keep it. Hold **⌥** while clicking the menu bar icon to see them once, with mode numbers and pixel sizes.
- Below the cards: your presets, the last change an agent or the command line made (with Undo), Mirror Displays, Custom Resolutions…, Settings… and Quit Resolute.

Right-click or Control-click the icon for the classic menu, which keyboard and VoiceOver users may prefer. While a hidden mode is on trial the icon turns orange and counts down; while a display that went dark is awaited, it shows a waiting state.

## The window

The window opens from the panel's title, a display's card, or Settings… (⌘,). Resolute is in the Dock and ⌘Tab while it is open; ⌘Q closes it, and Quit Resolute in the panel (or ⌃⌥⌘Q) quits. The Dock icon's menu switches sizes and refresh rates, applies presets and mirrors displays, with listed modes only.

- **Resolution**: the same sizes and refresh rates as the panel, and every mode in a table.
- **Custom Resolutions** and **Picture & Name** edit the display's override file (below). One Save writes them together.
- **Not Connected** lists displays that have an override file but aren't plugged in, so you can edit theirs too.
- **Presets**, **History** and **Settings** (General, Command Line & Agents, About).

## The command line

The `resolute` command is inside the app. Settings › Command Line & Agents › Install… (also in Welcome) links it into `/usr/local/bin`, asking for an administrator password when that folder isn't yours to write, and Uninstall… removes the link. `make install` makes the same link.

```text
$ resolute
0  Built-in Retina Display  (id 1, vendor 610, product a050, main, built-in)
   1728 × 1117 HiDPI (3456 × 2234 px) @ 120 Hz, mode 54

$ resolute modes                  # grouped; --raw lists every mode, --all adds hidden ones
$ resolute set 1496x967           # keeps the current refresh rate
$ resolute set 3456x2234@1x       # the native resolution at 1×
$ resolute set --refresh 60       # keeps the resolution
$ resolute set --default
$ resolute set 1920x1080 -d DELL --session   # another display, until you log out
$ resolute set --mode-id <id> --allow-hidden  # a hidden mode from `resolute modes --all --raw`: kept only if a person keeps it
$ resolute mirror toggle
$ resolute preset save Coding     # every display's mode now, and mirroring
$ resolute preset apply Coding    # listed modes only; --dry-run shows what would change
$ resolute history                # the last 7 days of changes, from the app and the command line
$ resolute scaling plan -d ASUS   # sharp, Retina-style sizes for a 1080p or 1440p monitor
$ sudo resolute scaling on -d ASUS
$ resolute displays --json
$ resolute doctor                 # versions, displays, modes and overrides, for a bug report
```

`-d` takes `main`, an index from `resolute displays`, `id:<number>`, or part of a display's name. `resolute help <command>` explains the rest.

Only a person can keep a hidden mode. When the Resolute app is running, `resolute set --allow-hidden` asks on the display being tried, in the app's Keep/Revert dialog, which names the agent or terminal that asked; otherwise it asks in the terminal, and with neither it changes nothing. A command an agent runs is never asked in the terminal, where the agent could answer: without the app it changes nothing. If the app is already asking a Keep/Revert question, is about to, or another command is still putting its previous mode back, the command changes nothing and says the app is busy; run it again once that question is answered. With Settings › Command Line & Agents › Hidden modes asked for from the command line set to Don't allow, it changes nothing either. A kept hidden mode lasts until you log out. Ctrl-C reverts and closes the dialog, and `set --json` says how the trial ended.

Every switch from the app and the command line is kept in History for 7 days, with who asked for it: `resolute history` lists it, and the app's History page can undo it.

To give an agent the commands, the JSON keys and the hidden-mode rule, use Copy Agent Instructions in Settings › Command Line & Agents; Install Claude Code Skill… there writes them where Claude Code finds them.

With `--json`, every key is always present, with `null` when there is no value; [docs/json.md](docs/json.md) lists them. Vendor and product IDs are hex strings, the way `--vendor` and `--product` take them. `resolute --generate-completion-script zsh` (or `bash`, `fish`) prints shell completions.

Resolute logs each mode switch and each change to an override file. `log show --predicate 'subsystem == "com.omarhanafy.Resolute"' --info --last 1h` shows the last hour; `resolute doctor` prints the same command.

## Custom resolutions

macOS reads per-display override files from `/Library/Displays/Contents/Resources/Overrides`. A display's **Custom Resolutions** tab in the window, and `resolute overrides`, edit the `scale-resolutions` list in those files, so you can add modes a display does not offer, such as 2560 × 1080 HiDPI on a 5120 × 2160 monitor. Its **Picture & Name** tab sets the name macOS shows for the display and the picture System Settings › Displays draws for it, in the same file.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/custom-resolutions-dark.png">
  <img src="docs/images/custom-resolutions.png" width="860" alt="A display's Custom Resolutions tab in the window: the DELL U2723QE's installed override lists 5120 × 2160 1× and 2560 × 1080 HiDPI, with Add Resolution…, Remove, Restore Backup…, Remove Override… and Show in Finder">
</picture>

- The list shows every entry in the file, in the file's order. Adding a HiDPI resolution also adds a 1× entry at its rendered size, as RDM did, unless the list has one; removing the HiDPI entry removes that 1× entry only if it was added with it in the same edit. Removing a 1× entry that a HiDPI entry renders at gets a note, with a way to put it back.
- Saving asks for an administrator password. The file being replaced is first copied to `/Library/Application Support/Resolute/Backups`. **Restore Backup…** (or `sudo resolute overrides restore`) puts one back, and `sudo resolute overrides prune` deletes old ones.
- If the file changed after you opened it, for example through `resolute overrides`, Resolute reads it again or, when you have unsaved changes, asks before saving over it.
- New modes appear after you reconnect the display or restart the Mac.
- Overrides add logical sizes; they do not add cable bandwidth, new panel pixels or refresh timings. Confirm refresh again after choosing a size. On Apple silicon Macs, macOS may ignore custom scaled resolutions for some displays.
- Privileged writes refuse linked files, special files, redirected directories and paths writable by other users. An override affects every monitor sharing its vendor/product IDs.
- **Remove Override…** (or `sudo resolute overrides reset -d <display>`) deletes the file and returns the display to its defaults.

```sh
resolute overrides list
sudo resolute overrides add 2560x1080 -d DELL              # HiDPI, looks like 2560 × 1080
sudo resolute overrides add 3440x1440 --standard -d DELL   # a 1× mode
sudo resolute overrides remove 2560x1080 -d DELL
sudo resolute overrides reset -d DELL
resolute overrides backups -d DELL                      # newest first
sudo resolute overrides restore 1 -d DELL               # puts the newest back
sudo resolute overrides prune --keep 5 --all            # deletes older backups
```

## Recovery and limitations

For a hidden-mode trial, wait for the countdown to restore the previous mode if the picture is unusable: 15 seconds, unless you chose a longer trial in Settings › General. Keep the app or terminal running while it attempts recovery. If the display disconnects, reconnect it. If automatic restoration fails, use a working screen to inspect `resolute displays` and `resolute modes -d <display>`, then select a known usable mode or `resolute set --default -d <display>`. Display and mode IDs can change on reconnect; read them again instead of reusing old IDs. Logging out ends a session-scoped trial.

For a custom override, use **Restore Backup…** to return to a previous file, or **Remove Override…** to remove the installed override, then reconnect the display or restart. These changes require administrator authorization and apply to every monitor sharing the same vendor/product IDs. Uninstalling the app does not undo an override.

Automatic recovery depends on the process remaining alive and macOS accepting the restore. It cannot guarantee recovery after Force Quit, a crash, power/input changes or a disconnected display. Private macOS APIs and override behavior can change between OS versions. Resolute does not control DDC brightness/input/power, create virtual displays, or configure HDR/chroma. Render-buffer dimensions do not prove physical output timing or cable bandwidth.

## How it works

Resolute asks CoreGraphics for every mode, including the low-resolution duplicates it usually hides. It also reads the private SkyLight mode list that RDM relied on, which can include modes CoreGraphics leaves out. Before trusting that list, Resolute decodes every record and checks it against CoreGraphics; if the record layout changes in a future macOS, hidden modes disappear instead of showing wrong values. Listed modes are switched with the public `CGConfigureDisplayWithDisplayMode`; only hidden ones use `CGSConfigureDisplayMode`.

The macOS 27 record layout is documented in [docs/design/2026-09-25-resolute-design.md](docs/design/2026-09-25-resolute-design.md). [docs/new-macos-release.md](docs/new-macos-release.md) lists what to check on each new macOS release, starting with `swift Scripts/capture-mode-fixture.swift`, which dumps a display's raw records.

## Development

```sh
make build       # swift build
make test        # unit tests (Swift Testing): the library, the design system, the command line and the app
make lint        # shellcheck on the scripts
make live-test   # also switches the main display's refresh rate for a moment and back
make app         # dist/Resolute.app and dist/resolute
make package     # dist/Resolute-<version>.zip, .dmg and SHA256SUMS from an ad hoc build, to check the packaging
make release     # the same as a release: needs a clean, pushed checkout; see Build from source
make gallery     # every design-system and app scene as pictures in .build/gallery
make assets      # embeds the artwork in Design/ again after a Figma export
make icon        # regenerates Resources/AppIcon.icns
```

[CONTRIBUTING.md](CONTRIBUTING.md) covers changes and bug reports. [TESTING.md](TESTING.md) lists the checks that need a person and a screen. [The production review](docs/production-readiness.md) records the current evidence and remaining release gates. [CHANGELOG.md](CHANGELOG.md) lists what changed in each version.

On every push to `main` and every pull request, CI (`.github/workflows/ci.yml`) lints the scripts and the workflow, then builds, runs the tests and packages the app on Apple silicon with Xcode 16.0 on macOS 15, Xcode 26.6 on macOS 26 and Xcode 27.0 on GitHub's Xcode 27 image. On each it then checks the built app (`Scripts/ci-checks.sh`): its seal, hardened runtime and contents, its command-line switches, a dry-run ZIP and DMG, `resolute overrides` writing, backing up, restoring and removing an override in `/Library` as root for a display nobody has, launching and quitting the app, and a render of the app's scenes kept as an artifact. It runs only while the repo is public; while it's private, a run only happens when a maintainer starts one by hand. No job runs macOS 14.

`Resolute.app/Contents/MacOS/Resolute --dump-menu` prints the menu as it would appear, and `--render-editor file.png` captures the Custom Resolutions window without showing it (the terminal needs the Screen Recording permission). `Scripts/render-gallery.sh <folder>` draws every scene of the design gallery with sample displays, in Light and Dark; the pictures in `docs/images` are its `displays.custom-resolutions.saved` scene.

## Credits

Resolute is new code. The idea and the override-file format come from RDM by Avi Alkalay and its forks, including usr-sse2's resolution editor; display mirroring follows fcanas/mirror-displays.

## License

MIT. See [LICENSE](LICENSE).
