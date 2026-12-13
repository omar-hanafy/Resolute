# Checking a new macOS release

Resolute depends on three things macOS does not document: the layout of the private SkyLight mode records, the format of display override files, and the IORegistry keys that say how large an image a Mac can draw for an external display, which Sharp Scaling plans by. Run these checks on each new major macOS release, betas included, on as many Macs and displays as you can.

## 1. Mode records

1. `swift Scripts/capture-mode-fixture.swift --list` lists the online displays and their IDs.
2. Capture each display: `swift Scripts/capture-mode-fixture.swift <id> > Tests/ResoluteKitTests/Fixtures/<mac>-<display>-macos<version>.json`, for example `m2pro-builtin-macos28.json`. The script only reads.
3. Run `swift test`. `CapturedFixtureTests` checks that every capture's records agree with CoreGraphics.
4. Run `resolute doctor`. Each display should say "hidden modes available".
   - If it says "hidden modes ignored", the record layout changed. Compare a captured record with the offsets table in [the design document](design/2026-09-25-resolute-design.md) and update `PrivateModeRecord`.
   - Until then, Resolute offers only the modes CoreGraphics lists, which is safe.
5. Run `make live-test`. It switches the main display's refresh rate for a moment and back.

## 2. Override files

`swift test` also runs `ShippedOverrideTests`. It reads every override file macOS ships and checks that Resolute writes each one back unchanged. A failure names the file, which means a new kind of entry or key. Inspect it with `plutil -p <file>`.

## 3. Sharp Scaling's drawing limit

On an Apple silicon Mac with a standard 1080p or 1440p monitor connected, run `resolute scaling plan -d <monitor>`. Its first line should end with "this Mac draws up to N px wide on it".

- If it ends with "this Mac doesn’t say how wide it can draw on it", the keys changed. Look for `IOMFBMaxSrcPixels` in `ioreg -l -w0` and update `DrawingLimit`.
- Until then, Resolute plans every size and names the ones macOS skipped once the display has reconnected, which is safe.

## 4. A new Xcode

1. Run `make app`. `Scripts/build-app.sh` fails when it could not write `Metadata.appintents`, which Shortcuts and Spotlight find Resolute's actions by. [The integrations notes](../Sources/ResoluteApp/Integrations/README.md) say how the script chooses the processor's options.
2. Guard API that only the new SDK has with `#if compiler`, as the [platform notes](design/2026-10-28-ui-redesign.md#platform-notes) describe. CI keeps Xcode 16.0, so the package must still build with Swift 6.0.
3. Add the new Xcode to the matrix in `.github/workflows/ci.yml`, and its runner label to `.github/actionlint.yaml` when actionlint doesn't know it yet.
4. Run `make gallery` and look at the panel, the window and the dialogs in Light and Dark: materials and the menu bar change between releases.

## 5. By hand

Work through [TESTING.md](../TESTING.md), at least the sections on the panel and the menu bar icon, hidden modes and custom resolutions.

Commit the new captures, and note the release in CHANGELOG.md.
