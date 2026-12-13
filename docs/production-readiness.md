# Release review — 0.4.0, 2026-12-13

This record covers the 0.4.0 release candidate: what was reviewed, what was fixed, what was run and what was not. It replaces the 0.3.0 record as the current evidence; that record follows below unchanged. Results describe the commit named here and do not automatically cover later changes.

## Candidate and environment

- Reviewed range: `77a16d3` (the `v0.3.0-beta.1` packaging commit) to `d64b417` on `main`, then the fixes on the `production-ready` branch up to `d91563f`.
- Version **0.4.0**, build 216.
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
| History and presets | History keeps the order changes ended in when the clock was set meanwhile, for reading and for pruning. New Preset says which displays it left out. A refresh rate chosen from listed rates never starts a hidden-mode trial. A switch made while a revert waited is recorded from the mode that revert restored. |
| Sharp Scaling | The switch a setup asks for goes only to the display it was asked for, for the user who asked, and only while that display still uses the mode it used then. It waits out a command's question, a hidden mode and a mirror set, and is not made again after `resolute scaling on --switch` made it. Remove… stays within reach when a single size was added. The page shows what the file holds after `resolute scaling` or the window's editors changed it, and a switch chosen for sizes that are saved already is saved. A reconnect during the password prompt is not taken for macOS skipping the sizes, and the app says the same about skipped sizes after a relaunch. |
| Shortcuts, window, quitting | Recording a shortcut ends when its window closes or loses the keyboard, and refuses app commands, Resolute's own menu commands and macOS shortcuts. A logout is not held up by the waiting-revert question. ⌘Q closes Welcome. Install… links the command only from a copy of the app that stays where it is. |
| Design | Warning text meets 4.5:1 on the window of macOS 14 and 15. A symbol macOS 14 lacks is gone, and a test compares every symbol with the deployment target. A display that is away has one name everywhere. |
| Build and release | Every build is signed with the hardened runtime. A release refuses a checkout that is not clean, pushed and a full clone, and names the commit it built. Install and uninstall read their folders the same way. |

## Verification

- **Automated suite:** 1,429 tests (562 library, 46 script, 116 command-line, 192 design and 513 app tests) passed locally on the final commit, no failures, 0 compiler warnings. Skips are the opt-in live tests and one case-sensitive-volume test; they are not hardware validation.
- **Hosted CI:** [run 49042153786](https://github.com/omar-hanafy/Resolute/actions/runs/49042153786) passed on `d91563f`:

| Runner label | Selected Xcode | Build | Automated tests | App checks |
| --- | --- | --- | --- | --- |
| `macos-15` | 16.0 | Passed | Passed | Passed |
| `macos-26` | 26.6 | Passed | Passed | Passed |
| `xcode-27` | 27.0 | Passed | Passed | Passed |

  The app checks are `Scripts/ci-checks.sh`: the bundle's seal, hardened runtime and contents; the app's command-line switches; a dry-run ZIP and DMG; `resolute overrides` writing, backing up, restoring and removing an override in `/Library` as root for a display nobody has; launching the app and quitting it; and a render of the app's scenes. The script tests run as a step of their own, after the others, since they wait on subprocesses. On the way to this run, hosted runners found what the local Mac could not: a disk image option macOS 15 lacks, two closures Xcode 16.0 refuses, and tests that waited on real time while a shared runner stalled for 13 to 20 seconds. All are fixed in the commits before `d91563f`.
- **Lint:** ShellCheck, actionlint and zizmor (`--offline --strict-collection`) pass.
- **Gallery:** all 302 scenes rendered on macOS 27 in Light and Dark; the 96 app scenes were looked at one by one. Nothing was clipped, blank or overlapping.
- **Distribution:** `XCODE_TEAM=<team> Scripts/release.sh` built `d91563f`, signed it with the Developer ID certificate through the Xcode account and had Apple notarize it. Checked on the ZIP's copy and on the copy in the disk image: `codesign --verify --deep --strict` passes with the hardened runtime on the app and on `resolute`; `stapler validate` finds the ticket; `spctl` accepts both as "Notarized Developer ID"; `SHA256SUMS` matches; the notarized `resolute doctor` and the app's `--dump-menu` run. The disk image itself is not signed. This record was added in the commit after `d91563f` and changes no code. One later commit, `4b5eb82`, makes the release script try again when the disk image it just made is still busy, which a hosted macOS 15 runner ran into; it changes no file of the app, and [run 49044579773](https://github.com/omar-hanafy/Resolute/actions/runs/49044579773) passed on it. After that, CI runs the tests one at a time: started all at once on a three-core runner they took four times as long as locally, and tests that wait for a dialog, an answer or a trial's end ran out of time, a different one in each of two runs with no change to the code.

## Not verified, and remaining limits

1. **macOS 14**, the deployment target, has not been run: no hosted runner offers it and none was at hand. macOS 15 is the oldest version the tests ran on.
2. **External displays.** Only the built-in display was connected. Hidden modes on a real monitor, mirroring, hot-plug during a trial, sleep and wake, and Sharp Scaling on a 1080p or 1440p monitor need the by-hand checks in [TESTING.md](../TESTING.md).
3. **The administrator prompt from the app.** The privileged write, backup, restore and removal ran as root on hosted runners through the command-line tool. The app's own password prompt for the same script was not clicked through here.
4. **Interactive checks.** Shortcuts recording, the Welcome window, Launch at Login, the Shortcuts app's actions and VoiceOver were exercised through their models and rendered scenes, not by hand.
5. **Notarization route with `notarytool`** (`SIGN_IDENTITY` + `NOTARY_PROFILE`) has not been run; the Xcode-account route is the one that was.
6. The limits the 0.3.0 record lists for display identity and recovery boundaries still hold.

---

