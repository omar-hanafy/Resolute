# Contributing to Resolute

Resolute targets Apple silicon. Read the [validation record](docs/production-readiness.md) before treating a build, passing test or successful mode switch as evidence for broader hardware support.

## Build and check

Use macOS 14 or later and Xcode 16 or later with Swift 6.0 or later. Local validation used Xcode 27 / Swift 6.4. CI builds, tests and packages the app with Xcode 16.0, 26.6 and 27.0; the validation record names the revision it last passed on. Xcode 16.0 is the oldest of them, so a change has to compile with Swift 6.0 and the macOS 15 SDK: the [platform notes](docs/design/2026-10-28-ui-redesign.md#platform-notes) say how newer API is guarded. No CI job runs macOS 14, the deployment target, so say so when a change has not been run there. Select the intended Xcode command-line tools before running:

```sh
make build
make test
make lint        # requires ShellCheck on PATH
make app         # builds an ad hoc signed arm64 app in dist/, with the hardened runtime
make package     # packages it as a ZIP and a DMG, to check the packaging
```

`make test` runs the library, design system, CLI and app tests. Live display mutations are opt-in. `make live-test` briefly switches the main display and restores it; use `RESOLUTE_LIVE_DISPLAY=<display-name> make live-test` to target another display. Run it locally while able to inspect and recover the screen. See [TESTING.md](TESTING.md) for optional scale/hidden-mode probes and manual checks. Keep manual checks unmarked when they have not actually been run.

`Scripts/ci-checks.sh` holds the checks CI makes on the built app; each says what it expects. `bundle`, `diagnostics`, `packages` and `gallery <folder>` run anywhere after `make app`. `overrides` and `launch` run only on a hosted runner, since one writes to `/Library` as root and the other starts and quits Resolute; `RESOLUTE_CI_ROOT=<folder> Scripts/ci-checks.sh overrides` runs the override round trip on a staged copy instead, without sudo.

## Propose a change

Keep each pull request focused on a reproducible problem or a clear behavior change. Include what changed, the relevant checks and their results, and the Mac/OS/display setup for hardware claims. Add regression coverage for changes to mode selection, confirmation/recovery, display identity, the channel between `resolute` and the app, or privileged file handling. A fake-backed unit test does not establish working hardware behavior.

- `Sources/ResoluteKit` owns display models, system integration, override storage, presets, History, Sharp Scaling plans and the channel `resolute` uses to ask the app.
- `Sources/ResoluteDesign` owns the design system: tokens, materials, pictures and components. It takes plain values and knows nothing about displays.
- `Sources/ResoluteApp` owns the menu-bar app: the panel, the window, the confirmation flow and Settings.
- `Sources/resolute` owns the CLI and structured output.
- `Scripts` owns local build, install, uninstall and packaging.

[The redesign document](docs/design/2026-10-28-ui-redesign.md) has the module layout, the design-system rules and the decisions made while building. For a change to the interface, render the gallery with `make gallery` (the terminal needs the Screen Recording permission) and compare the scenes it touches in Light and Dark.

Preserve the CLI's documented [JSON contract](docs/json.md). Validate private-mode records against public modes and reject unknown layouts. Keep privileged override operations constrained to validated files and directories. For new macOS support, follow [the OS validation checklist](docs/new-macos-release.md).

## Report a bug

Open an [issue](https://github.com/omar-hanafy/Resolute/issues) with the steps to reproduce, expected and actual behavior, Resolute version or commit, macOS version, Mac model, and display/cable/adapter setup. Include `resolute doctor` (Copy Report in Settings › Command Line & Agents copies it); for mode problems, include `resolute modes -d <display> --all --raw` and say whether the display recovered.

Review diagnostics before posting. `resolute doctor` omits display serial numbers, but reports hardware details and override paths; other commands, fixtures and logs may contain identifiers or personal paths. Include only the relevant, redacted output. Do not post credentials or sensitive security exploit details in a public issue. Use the private reporting channel in [SECURITY.md](SECURITY.md) for vulnerabilities.

## License

Contributions are made under the project's [MIT license](LICENSE). Preserve third-party notices when changing bundled dependencies or distribution packaging.
