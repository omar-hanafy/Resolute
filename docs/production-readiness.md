# Release review — 0.4.0, 2026-12-13

This record covers the 0.4.0 release candidate: what was reviewed, what was fixed, what was run and what was not. It replaces the 0.3.0 record as the current evidence; that record follows below unchanged. Results describe the commit named here and do not automatically cover later changes.

## Candidate and environment

- Reviewed range: `77a16d3` (the `v0.3.0-beta.1` packaging commit) to `d64b417` on `main`, then the fixes on the `production-ready` branch up to `81baa63`.
- Version **0.4.0**, build 223.
- Local runs: **macOS 27.2.1 (26B131), Mac17,7, arm64**, **Xcode 27.2 (27B52), Swift 6.4.2**. Only the built-in display (3024 × 1964) was connected.
- Hosted runs: GitHub's `macos-15` with Xcode 16.0 (Swift 6.0), `macos-26` with Xcode 26.6 and `xcode-27` with Xcode 27.0.

## Review

Eight independent reviewers each read one part of the 0.4.0 changes in full on a frozen copy: the hidden-mode trial in the app and in the command, the channel between `resolute` and the app, the override store and its privileged writes, Sharp Scaling, History and presets, the shell (window, shortcuts, quitting, Welcome), the design system and gallery, and the build and release scripts. Every finding was checked against the code, reproduced with a failing test where a test could show it, fixed, and covered by a regression test that fails without the fix.

A second round reviewed the fixes that reach beyond their own code path. Two fresh reviewers covered the trial flow (command, channel, app) and the stores and model (History, override reading, presets, refresh rates). The first found one more defect of the kind the first round had found, fixed since (see the table). The second found none. The second round did not reach everything: the Sharp Scaling fixes, the shell fixes, the release scripts with the CI checks, and the fix the second round itself led to were read and tested by their author only, with no second independent reader.

## Defects fixed

| Area | Result |
| --- | --- |
| Building | The app and its tests compile with Xcode 16.0 again; `main` had stopped building there. |
| Hidden-mode trial, command | Closing the terminal window during the Keep prompt, or losing the reader of a pipe, no longer ends the command before it puts the previous mode back. A command an agent runs is never asked in the terminal. |
| Channel between command and app | A command is told the app is busy, and changes nothing, from another command's hello until that command's trial is over, its previous mode back; while the app's own question is up or the app is switching; and while the app puts back the mode of a command that was killed. Before, an overlapping command could leave a hidden mode nobody kept. The app starts no trial of its own during a command's trial. |
| Agent dialog | Its answer reaches the command while an alert is up. A Keep clicked in time used to arrive after the command had reverted. |
| Override store | The overrides macOS ships as hard links of one file (59 on macOS 27) can be read and edited again; installed files and backups keep the single-link rule. A very large width in Add Resolution no longer ends the app. |
| History and presets | Writers that make History's lock file at the same moment all keep their entry. History keeps the order changes ended in when the clock was set meanwhile, for reading and for pruning. New Preset says which displays it left out. A refresh rate chosen from listed rates never starts a hidden-mode trial. A switch made while a revert waited is recorded from the mode that revert restored. |
| Sharp Scaling | The switch a setup asks for goes only to the display it was asked for, for the user who asked, and only while that display still uses the mode it used then. It waits out a command's question, a hidden mode and a mirror set, and is not made again after `resolute scaling on --switch` made it. Remove… stays within reach when a single size was added. The page shows what the file holds after `resolute scaling` or the window's editors changed it, and a switch chosen for sizes that are saved already is saved. A reconnect during the password prompt is not taken for macOS skipping the sizes, and the app says the same about skipped sizes after a relaunch. |
| Shortcuts, window, quitting | Recording a shortcut ends when its window closes or loses the keyboard, and refuses app commands, Resolute's own menu commands and macOS shortcuts. A logout is not held up by the waiting-revert question. ⌘Q closes Welcome. Install… links the command only from a copy of the app that stays where it is. |
| Design | Warning text meets 4.5:1 on the window of macOS 14 and 15. A symbol macOS 14 lacks is gone, and a test compares every symbol with the deployment target. A display that is away has one name everywhere. |
| Build and release | Every build is signed with the hardened runtime. A release refuses a checkout that is not clean, pushed and a full clone, and names the commit it built. Install and uninstall read their folders the same way. |

## Verification

- **Automated suite:** 1,430 tests (562 library, 47 script, 116 command-line, 192 design and 513 app tests) passed locally on the final commit, no failures, 0 compiler warnings. Skips are the opt-in live tests and one case-sensitive-volume test; they are not hardware validation.
- **Hosted CI:** [run 49050854375](https://github.com/omar-hanafy/Resolute/actions/runs/49050854375) passed on `81baa63`:

| Runner label | Selected Xcode | Build | Automated tests | App checks |
| --- | --- | --- | --- | --- |
| `macos-15` | 16.0 | Passed | Passed | Passed |
| `macos-26` | 26.6 | Passed | Passed | Passed |
| `xcode-27` | 27.0 | Passed | Passed | Passed |

  The app checks are `Scripts/ci-checks.sh`: the bundle's seal, hardened runtime and contents; the app's command-line switches; a dry-run ZIP and DMG; `resolute overrides` writing, backing up, restoring and removing an override in `/Library` as root for a display nobody has; launching the app and quitting it; and a render of the app's scenes. The tests run one at a time, and the script tests as a step of their own. On the way to this run, hosted runners found what the local Mac could not: a disk image option macOS 15 lacks, two closures Xcode 16.0 refuses, and tests that waited on real time while a shared runner stalled for 13 to 20 seconds. The release script could not open a disk image it had just made, and tries again now. On macOS 15, of several writers that made History's lock file at the same moment one was told the file was missing and lost its entry; it asks again now. Started all at once on a three-core runner the tests took four times as long as locally and ran out of time in a different place in each run, so CI runs them one at a time. All are fixed in the commits before `81baa63`.
- **Lint:** ShellCheck, actionlint and zizmor (`--offline --strict-collection`) pass.
- **Gallery:** all 302 scenes rendered on macOS 27 in Light and Dark; the 96 app scenes were looked at one by one. Nothing was clipped, blank or overlapping.
- **Distribution:** `XCODE_TEAM=<team> Scripts/release.sh` built `81baa63`, signed it with the Developer ID certificate through the Xcode account and had Apple notarize it. Checked on the ZIP's copy and on the copy in the disk image: `codesign --verify --deep --strict` passes with the hardened runtime on the app and on `resolute`; `stapler validate` finds the ticket; `spctl` accepts both as "Notarized Developer ID"; `SHA256SUMS` matches; the notarized `resolute doctor` and the app's `--dump-menu` run. The disk image itself is not signed. This record's last edit is the commit after `81baa63` and changes no code.

## Not verified, and remaining limits

1. **macOS 14**, the deployment target, has not been run: no hosted runner offers it and none was at hand. macOS 15 is the oldest version the tests ran on.
2. **External displays.** Only the built-in display was connected. Hidden modes on a real monitor, mirroring, hot-plug during a trial, sleep and wake, and Sharp Scaling on a 1080p or 1440p monitor need the by-hand checks in [TESTING.md](../TESTING.md).
3. **The administrator prompt from the app.** The privileged write, backup, restore and removal ran as root on hosted runners through the command-line tool. The app's own password prompt for the same script was not clicked through here.
4. **Interactive checks.** Shortcuts recording, the Welcome window, Launch at Login, the Shortcuts app's actions and VoiceOver were exercised through their models and rendered scenes, not by hand.
5. **Notarization route with `notarytool`** (`SIGN_IDENTITY` + `NOTARY_PROFILE`) has not been run; the Xcode-account route is the one that was.
6. The limits the 0.3.0 record lists for display identity and recovery boundaries still hold.

---

# Release-candidate validation — 2026-09-25

Resolute 0.3.0 is an Apple silicon beta / release candidate. This record describes local validation of recovery, privileged file handling and release packaging. It does not establish full hardware coverage or readiness for notarized distribution. Test results below describe the reviewed working tree on this date; they do not automatically cover later changes.

## Candidate and environment

- Review started from `b499b27`; the results below cover the subsequent recovery, filesystem and packaging changes in the 0.3.0 candidate.
- Version: **0.3.0**. A GitHub `v0.3.0` draft existed at review time; a draft is not a published or validated distribution.
- Runtime: **macOS 26.7 (25G229), Mac17,7, native arm64**. Compiler: **Xcode 27.0 (27A266a), Swift 6.4**, macOS 27 SDK. Building with that SDK is not evidence of running on macOS 27.
- Only the built-in display was connected: **1512 × 982 logical**, **3024 × 1964 render buffer**, **120 Hz reported**. The external GM34-CWQ's override was present but its monitor was disconnected.

## Defects fixed

| Area | Result |
| --- | --- |
| Hidden-mode confirmation | Refuse unattended hidden switches before mutation. Bound all input reads by one monotonic deadline; partial input and terminal signal flushing cannot leave a blocking read. Only `y` or `yes` keeps a CLI trial. |
| Recovery | Verify the current state before Keep and after private rollback; retain refused restores for retry. Bind recovery to display identity and mode properties, and resolve changed IDs conservatively. A trial needs an enumerated target and a known return mode. |
| App lifecycle | Late Keep clicks revert. Escape only closes its own confirmation. Quit and other actions cannot interrupt a trial or override write; abandoning pending recovery requires an explicit choice. |
| Editor | Keep saves, Add Resolution and discard dialogs associated with the intended display through disconnects, selection changes and external edits. |
| Privileged overrides | Reject symlinks, hardlinks, special files, redirected parents and writable/ACL-bearing privileged paths. Validate backup identity before restore/prune and read regular files without blocking on FIFOs. |
| Enumeration | Reject malformed private dimensions and conflicting mode IDs; reject ambiguous exact display names; release CoreDisplay framework handles. |
| Compiler and test compatibility | Account for older ScreenCaptureKit concurrency annotations, simplify typed resolution-byte decoding, and test lock deadlines/cancellation with a controlled clock while retaining real filesystem locks. |
| Install and distribution | Stage the new app before replacing the working installation; preserve unrelated CLI files/links. Build arm64 by default, retain `UNIVERSAL=1`, and include project/dependency license texts. Pin CI checkout and verify the downloaded linter checksum. |

## Verification

- **The automated suite passed with no failures.** The final pre-publication run reported 456 tests: 272 library/script, 83 CLI and 101 app tests. That total includes eight explicit skips: seven opt-in live tests and one case-sensitive-volume test on this case-insensitive volume. Skips are not hardware validation. They cover injected disconnects, changing identities/catalogs, rollback refusals, modal lifecycle, filesystem attacks, conflicts, backup round trips and install failures. Script integration tests run serially. Lock timeout/cancellation and prompt interruption checks use controlled clocks or event ordering; command-runner progress is established by real subprocess startup and a Swift-controlled release gate. Its separate watchdog only releases a deadlock and makes the test fail.
- **5 live tests passed** on the built-in display, including public CoreGraphics switching, private SkyLight switching and the trial/revert path. These briefly changed refresh at the same resolution using application-lifetime scope, then restored the original mode. All 132 private/public mode records remained trusted.
- The actual Custom Resolutions window was rendered through ScreenCaptureKit and visually inspected; menu diagnostic output also completed. This proves rendering, not every interactive accessibility or hardware scenario.
- Apple silicon release build and bundle signature checks passed with an **ad hoc** identity. ZIP/DMG packaging, checksums and included release notes were checked locally. These artifacts are not Developer ID signed or notarized.
- ShellCheck, actionlint 1.7.12, zizmor with `--offline --strict-collection` and `git diff --check` passed. CI definitions now select Apple silicon on macOS 15/Xcode 16, macOS 26/Xcode 26 and the Xcode 27 hosted preview. Hosted CI is run manually during preparation while the repository is private; see the [workflow runs](https://github.com/omar-hanafy/Resolute/actions/workflows/ci.yml) for the exact tested revision. The private-repository manual-run policy is preserved.

The hosted runner labels/toolchains were checked against [GitHub's runner inventory](https://github.com/actions/runner-images#available-images), [macOS 15 arm64 image](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md), and [Xcode 27 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md). The exact `xcode-27` label is registered in the linter configuration because its built-in label list predates that hosted preview.

## Remaining release gates and limits

1. **Distribution:** exercise Developer ID signing, notarization, stapling and Gatekeeper on the intended downloadable artifact. The keychain reported zero valid code-signing identities during this review; the successful local ad hoc build does not satisfy this gate.
2. **External hardware:** the GM34-CWQ follow-up below validates scaling, refresh switching and hidden-mode return. Mirroring, a controlled hotplug during recovery, sleep/wake, reboot and other display models still need [TESTING.md](../TESTING.md).
3. **Privilege integration:** production scripts and filesystem protections passed tests in isolated locations, including root-policy rejection without elevation. No real elevated installation/removal of a system override was performed in this review. Verify the complete administrator prompt, save, backup and restore path on a test Mac before distribution.
4. **OS coverage:** the hosted matrix below passed builds, automated tests and app packaging. The macOS 14 minimum still needs runtime validation; hosted runners do not establish external-display hardware support. Intel is optional compilation compatibility and was not tested here.
5. **Identity:** monitors reporting identical or missing serial numbers cannot always be distinguished. Rebinding to a changed display ID requires a unique nonzero serial match. Identical devices with reused IDs remain a hardware identity limitation; ambiguous recovery must not guess.
6. **Recovery boundaries:** Force Quit, crashes, power/input changes and indefinitely absent hardware can defeat automatic restoration. Recovery is not a separate watchdog service. Session trials end at logout. User-writable staging directories do not have the same parent-replacement protection as the root-owned production directories.

Resolute controls exposed display modes, mirroring and native scale overrides. It does not currently implement DDC brightness/input/power, virtual displays, HDR/chroma configuration, or negotiated link-bandwidth measurement. A render-buffer size is not physical output timing, and an override cannot guarantee refresh, bandwidth or lossless scaling.

## Connected GM34-CWQ follow-up — 2026-09-25

The external monitor was connected over USB-C at **2580 × 1080 HiDPI, 5160 × 2160 backing, 144 Hz** with the existing override byte-for-byte unchanged. The display ID was 3; the built-in screen remained main at ID 1. This exposed a test-coverage gap: main-only live tests would still exercise the built-in screen. The suite now accepts an explicit display selector and opt-in scale/hidden-mode probes.

**Seven live tests passed targeting GM34-CWQ.** Public and private refresh switching returned to 144 Hz. Resolution-only trials selected 3010 × 1260, 2752 × 1152, 2408 × 1008, 2236 × 936, 2064 × 864 and 1720 × 720 at 144 Hz, each returning to the original 2580 × 1080 mode. A genuinely hidden 2048 × 858 mode, rendered at 4096 × 1716 at 144 Hz, also applied and reverted. The hidden test exercises the real private setter; it is not the listed-mode stand-in used on the built-in screen.

Independent IORegistry/CG reports before and after agree on **3440 × 1440 physical output at 144 Hz**, four HBR2 lanes at 5.4 Gbit/s per lane, and unchanged modes, mirroring state and desktop bounds on both displays. CoreGraphics readback was checked at every tested size; physical-link timing was measured at the restored baseline before and after the sequence, not at every intermediate size. No profile was written and no manual color controls were changed. Active chroma, range and HDR were not measured by that collector; no optical frame-delivery or lossless-image claim follows.

Visual inspection after the sequence found readable text with no lingering flicker or black screen. This is subjective recovery evidence, not a measured chroma/optical-frame result. The raw before/after reports and live-test log are not included in this repository; these results are a recorded validation summary, not independently reproducible artifacts.

This verifies the current connected state and programmatic mode/revert paths. It does not certify a timed UI countdown, hotplug during recovery, sleep/wake or reboot. Interactive menu testing was not completed during this follow-up. The external-display follow-up added opt-in tests and documentation; it did not revalidate a new release artifact.

## Public-repository preparation

- Gitleaks 8.30.1 found no secrets in Git history across all reachable refs, or in a snapshot of tracked and non-ignored new files. The downloaded scanner was verified against its official release asset SHA-256. A clean scan is not a guarantee that every sensitive value can be detected.
- Historical text blobs contained no personal home-directory paths in a targeted scan. The tracked screenshot was reviewed for personal data. Git author attribution remains in history and becomes visible with the repository; history was not rewritten.
- The source license and bundled dependency license are included. Current build/contribution documentation identifies Apple silicon as the primary target and separates source availability from binary-distribution validation.
- Keep the release a draft/prerelease until the intended distribution checks are complete. Publishing the source does not require notarization; distributing a notarized app does.
- When making the repository public, enable and verify GitHub private vulnerability reporting if available, then document that working channel. It was unavailable while this repository was private. Public issues are for ordinary bugs, not confidential reports.

## Hosted preflight and final candidate

[Hosted CI run 36164896941](https://github.com/omar-hanafy/Resolute/actions/runs/36164896941) passed on source/test revision `3c18c6d`:

| Runner label | Selected Xcode | Build | Automated tests | App bundle |
| --- | --- | --- | --- | --- |
| `macos-15` | 16.0 | Passed | Passed | Passed |
| `macos-26` | 26.6 | Passed | Passed | Passed |
| `xcode-27` | 27.0 | Passed | Passed | Passed |

The Linux lint job also passed. Live display switching remains opt-in and was not exercised on hosted runners. Missing macOS ShellCheck is covered by the separate Linux lint job; volume-dependent and live-test skips do not count as passes.

Hosted preflight caught older-SDK/compiler incompatibilities, a failed app-version lookup being mistaken for a version, and test assumptions about process startup speed. These are fixed. Subprocess progress and shutdown tests now use startup handshakes and release gates, while lock-contention tests keep the lock held until the operation returns. A deliberately blocking subprocess-runner mutation failed the progress test in an isolated copy; the working implementation passed.

The final local automated run reported **456 tests with eight explicit skips and no failures**. This documentation update records the passed revision; it changes no application, library, CLI, script or test source. The refreshed draft release identifies its exact packaging commit and retains the signing/notarization and hardware limitations above. Repository visibility remains a separate publishing action.

## Public beta publication — 2026-09-25

The repository is public and [0.3.0 beta 1 is published as a prerelease](https://github.com/omar-hanafy/Resolute/releases/tag/v0.3.0-beta.1). Its ZIP, DMG and checksums remain the reviewed build 151 from `150fdce`; this publication documentation does not change the binaries. The beta remains ad hoc signed and not notarized, with the hardware and privilege-integration limits above unchanged.

GitHub private vulnerability reporting is enabled. See [SECURITY.md](../SECURITY.md) for the verified reporting channel. Public pushes and pull requests now trigger the configured CI automatically.

The public beta uses `v0.3.0-beta.1`, explicitly pointing to packaging commit `150fdce`. The pre-existing `v0.3.0` tag points to an older development commit and was preserved; it must not be used to identify the beta binaries. Archive filenames and the app version remain 0.3.0, build 151.
