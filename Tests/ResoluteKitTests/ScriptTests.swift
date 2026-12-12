import Foundation
import Testing

/// Checks the install/uninstall scripts: syntax, shellcheck, and the shared
/// quit-and-wait logic in Scripts/lib.sh. The quit-and-wait tests stub osascript, so
/// nothing here ever asks a real application to quit.
// These integration tests launch real child processes with bounded shutdown deadlines.
// Launching all install/uninstall scenarios together can starve a child before its
// first instruction and test scheduler pressure instead of the shutdown behavior.
@Suite(.serialized) struct ScriptTests {
    /// Tests/ResoluteKitTests/ScriptTests.swift -> Tests/ResoluteKitTests -> Tests -> repo root.
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static var scriptsDir: URL { repoRoot.appending(path: "Scripts") }
    static var libPath: String { scriptsDir.appending(path: "lib.sh").path }

    static var shellScripts: [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: scriptsDir, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.pathExtension == "sh" }.sorted { $0.path < $1.path }
    }

    /// Homebrew's shellcheck on Apple silicon or on Intel.
    static let shellcheckPath = ["/opt/homebrew/bin/shellcheck", "/usr/local/bin/shellcheck"]
        .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/shellcheck"
    static var shellcheckInstalled: Bool { FileManager.default.isExecutableFile(atPath: shellcheckPath) }

    // MARK: - Process running

    /// Runs a program synchronously, combining its stdout and stderr.
    @discardableResult
    private static func run(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Sources lib.sh with `osascript` replaced by `stub`, sets a fake BUNDLE_ID plus any
    /// `env` overrides, calls `quit_and_wait`, and returns its exit status. `osascript` is
    /// always a stub and BUNDLE_ID is always fake, so this never touches a real app.
    private static func quitAndWaitStatus(stub: String, env: [String: String] = [:]) throws -> Int32 {
        var script = "source \(shellQuote(libPath))\n"
        // Advance the quit deadline only when its polling loop sleeps. Process startup
        // and host scheduling must not consume this test's simulated deadline.
        script += "clock=0\ndate() { echo \"$clock\"; }\nsleep() { clock=$((clock + $1)); }\n"
        script += stub + "\n"
        script += "BUNDLE_ID=\(shellQuote("com.example.NotResolute"))\n"
        for (key, value) in env.sorted(by: { $0.key < $1.key }) {
            script += "\(key)=\(shellQuote(value))\n"
        }
        script += """
        rc=0
        quit_and_wait || rc=$?
        echo "$rc"
        """
        let result = try run("/bin/bash", ["-c", script])
        // The status is the last line; quit_and_wait prints what it is waiting for first.
        let lastLine = result.output.split(separator: "\n").last.map(String.init) ?? ""
        let status = Int32(lastLine.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(status != nil, "test harness did not print a status: \(result.output)")
        return status ?? -1
    }

    // MARK: - Syntax and lint

    @Test(arguments: shellScripts) func hasValidSyntax(script: URL) throws {
        let result = try Self.run("/bin/bash", ["-n", script.path])
        #expect(result.status == 0, "bash -n \(script.lastPathComponent):\n\(result.output)")
    }

    @Test(.enabled(if: shellcheckInstalled)) func scriptsPassShellcheck() throws {
        let result = try Self.run(Self.shellcheckPath, Self.shellScripts.map(\.path))
        #expect(result.status == 0, "\(result.output)")
    }

    // MARK: - unregister_login_item

    /// A fake Resolute.app whose "binary" records the arguments it was run with.
    private static func fakeApp(version: String?, in folder: URL) throws -> (app: URL, marker: URL) {
        let app = folder.appending(path: "Resolute.app")
        let executable = app.appending(path: "Contents/MacOS/Resolute")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleIdentifier": "com.example.NotResolute"]
        if let version { info["CFBundleShortVersionString"] = version }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        let marker = folder.appending(path: "ran")
        try Data("#!/bin/sh\necho \"$@\" > \(shellQuote(marker.path))\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return (app, marker)
    }

    @discardableResult
    private static func unregister(_ app: URL, timeout: Int = 5) throws -> String {
        let script = "source \(shellQuote(libPath))\nRESOLUTE_UNREGISTER_TIMEOUT=\(timeout)\nunregister_login_item \(shellQuote(app.path))"
        let result = try run("/bin/bash", ["-c", script])
        #expect(result.status == 0, "\(result.output)")
        return result.output
    }

    /// A fake Resolute.app 0.2.0 whose "binary" runs `body`.
    private static func fakeApp(running body: String, in folder: URL) throws -> URL {
        let (app, _) = try fakeApp(version: "0.2.0", in: folder)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: app.appending(path: "Contents/MacOS/Resolute"))
        return app
    }

    /// A build labelled 0.2 from before the flag existed starts the menu-bar app instead;
    /// it must not keep the uninstaller waiting.
    @Test func stopsABuildThatStartsTheAppInstead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let pidFile = folder.appending(path: "pid")
        let ready = folder.appending(path: "ready")
        let hold = folder.appending(path: "hold")
        let expired = folder.appending(path: "watchdog-expired")
        let app = try Self.fakeApp(running: """
            echo $$ > \(Self.shellQuote(pidFile.path))
            echo ready > \(Self.shellQuote(ready.path))
            read -r ignored < \(Self.shellQuote(hold.path))
            """, in: folder)
        #expect(mkfifo(ready.path, 0o600) == 0)
        #expect(mkfifo(hold.path, 0o600) == 0)
        let script = """
        source \(Self.shellQuote(Self.libPath))
        # The watchdog bounds a broken implementation; it never advances the tested clock.
        (
          /bin/sleep 30 &
          sleeper=$!
          trap 'kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null; exit' TERM
          wait "$sleeper"
          touch \(Self.shellQuote(expired.path))
          kill -KILL "$(cat \(Self.shellQuote(pidFile.path)))" 2>/dev/null
          kill -KILL $$
        ) >/dev/null 2>&1 &
        watchdog=$!
        cleanup() {
          result=$?
          kill "$watchdog" 2>/dev/null
          wait "$watchdog" 2>/dev/null
          if (( result != 0 )); then
            kill -KILL "$(cat \(Self.shellQuote(pidFile.path)))" 2>/dev/null
          fi
          exit "$result"
        }
        trap cleanup EXIT
        polls=0
        sleep() {
          [[ "$1" == "0.1" ]] || exit 91
          if (( polls == 0 )); then
            read -r started < \(Self.shellQuote(ready.path))
            [[ "$started" == ready ]] || exit 92
          fi
          kill -0 "$(cat \(Self.shellQuote(pidFile.path)))" || exit 93
          polls=$((polls + 1))
        }
        RESOLUTE_UNREGISTER_TIMEOUT=1
        unregister_login_item \(Self.shellQuote(app.path))
        [[ "$polls" == 10 ]] || exit 94
        """
        let result = try Self.run("/bin/bash", ["-c", script])
        #expect(result.status == 0, "\(result.output)")
        #expect(!FileManager.default.fileExists(atPath: expired.path), "the unregister operation hung")
        #expect(result.output.contains("Could not turn off Launch at Login: the app did not answer."))
        #expect(result.output.contains("Turn it off in System Settings > General > Login Items."))
        let pid = try #require(Int32(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) != 0, "the stand-in app is still running")
    }

    @Test func saysWhenLaunchAtLoginCannotBeTurnedOff() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try Self.fakeApp(running: "echo 'Operation not permitted' >&2; exit 1", in: folder)
        let output = try Self.unregister(app)
        #expect(output.contains("Could not turn off Launch at Login: Operation not permitted"))
        #expect(output.contains("Turn it off in System Settings > General > Login Items."))
    }

    /// 0.1 builds start the whole menu-bar app for a flag they don't know, which would
    /// leave the uninstaller waiting on it for ever, so only 0.2 and later are asked.
    @Test(arguments: [("0.1.0", false), (nil, false), ("0.2.0", true), ("1.4.2", true)])
    func asksOnlyBuildsThatKnowTheFlag(version: String?, runs: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (app, marker) = try Self.fakeApp(version: version, in: folder)
        try Self.unregister(app)
        let ran = try? String(contentsOf: marker, encoding: .utf8)
        #expect((ran != nil) == runs)
        if runs { #expect(ran == "--unregister-login-item\n") }
    }

    /// Older plutil versions print extraction errors to stdout, so output alone cannot
    /// establish that the installed app understands the unregister flag.
    @Test func doesNotStartTheAppWhenVersionExtractionFailsWithOutput() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (app, marker) = try Self.fakeApp(version: nil, in: folder)
        let script = """
        set -e
        source \(Self.shellQuote(Self.libPath))
        plutil() {
          echo 'Could not extract value, error: No value at that key path or invalid key path: CFBundleShortVersionString'
          return 1
        }
        unregister_login_item \(Self.shellQuote(app.path))
        """
        let result = try Self.run("/bin/bash", ["-c", script])
        #expect(result.status == 0, "\(result.output)")
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(result.output.contains("If you turned on Launch at Login, turn it off in System Settings > General > Login Items."))
    }

    // MARK: - quit_and_wait

    /// The app may be asking about unsaved changes when it is asked to quit; osascript
    /// must not wait (up to two minutes) for that answer before the timed wait begins.
    @Test func asksTheAppToQuitWithoutWaitingForItsAnswer() throws {
        let calls = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-calls-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: calls) }
        let stub = """
        polls=0
        osascript() {
          echo "$*" >> \(Self.shellQuote(calls.path))
          if [[ "$*" == *"to quit"* ]]; then return 0; fi
          if [[ -s \(Self.shellQuote(calls.path)) && $(wc -l < \(Self.shellQuote(calls.path))) -gt 2 ]]; then echo false; else echo true; fi
        }
        """
        #expect(try Self.quitAndWaitStatus(stub: stub) == 0)
        let sent = try String(contentsOf: calls, encoding: .utf8)
        #expect(sent.contains("ignoring application responses"))
    }

    /// `make release` publishes one version's changelog section, not the whole file.
    @Test func takesTheReleaseNotesForOneVersion() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Resolute notes \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let changelog = folder.appending(path: "CHANGELOG.md")
        try Data("""
            # Changelog

            ## 0.3.0 — 2026-09-25

            ### Added

            - Backups.

            ## 0.2.0 — 2026-09-24

            - Fixes.

            """.utf8).write(to: changelog)
        let notes = { (version: String) throws -> String in
            let script = "source \(Self.shellQuote(Self.libPath)); release_notes \(version) \(Self.shellQuote(changelog.path))"
            return try Self.run("/bin/bash", ["-c", script]).output
        }
        #expect(try notes("0.3.0") == "### Added\n\n- Backups.\n")
        #expect(try notes("0.2.0") == "- Fixes.\n")
        #expect(try notes("0.1.0").isEmpty)
    }

    @Test func quitAndWaitSucceedsAtOnceWhenNothingIsRunning() throws {
        let stub = """
        osascript() {
          if [[ "$*" == *"to quit"* ]]; then return 0; fi
          echo "false"
        }
        """
        #expect(try Self.quitAndWaitStatus(stub: stub) == 0)
    }

    @Test func quitAndWaitPollsThenSucceedsOnceTheAppStops() throws {
        // Reports the app running for the first three "is it running" polls, then stopped.
        // The counter lives in a file, not a shell variable: app_is_running captures
        // osascript's output with $(...), which runs the stub in a subshell, so a plain
        // variable assignment would not survive between calls.
        let stub = """
        polls="$(mktemp)"
        trap 'rm -f "$polls"' EXIT
        echo 0 > "$polls"
        osascript() {
          if [[ "$*" == *"to quit"* ]]; then return 0; fi
          local n; n="$(cat "$polls")"
          if (( n < 3 )); then
            echo $((n + 1)) > "$polls"
            echo "true"
          else
            echo "false"
          fi
        }
        """
        let status = try Self.quitAndWaitStatus(stub: stub)
        #expect(status == 0)
    }

    @Test func quitAndWaitGivesUpWhenTheAppNeverStops() throws {
        let stub = """
        osascript() {
          if [[ "$*" == *"to quit"* ]]; then return 0; fi
          echo "true"
        }
        """
        let status = try Self.quitAndWaitStatus(
            stub: stub,
            env: ["RESOLUTE_QUIT_TIMEOUT": "1"]
        )
        #expect(status == 1)
    }

    // MARK: - install.sh and uninstall.sh

    private static let fakeBundleID = "com.example.ResoluteScriptTests"

    /// Runs a program with `env` merged onto the current environment, combining stdout
    /// and stderr.
    @discardableResult
    private static func run(_ executable: String, _ arguments: [String], env: [String: String]) throws
        -> (status: Int32, output: String)
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in env { environment[key] = value }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// A throwaway "repo" with Scripts/{install,uninstall,lib}.sh copied from the real
    /// ones and a fake dist/Resolute.app, so install.sh never reaches build-app.sh.
    /// `Contents/MacOS/Resolute` records its arguments to CALLS_LOG (an environment
    /// variable `makeSandbox` sets) and prints "Launch at Login is off." for
    /// `--unregister-login-item`, like a build that knows the flag.
    private static func makeFakeRepo(in folder: URL, version: String) throws -> URL {
        let repo = folder.appending(path: "repo")
        let scripts = repo.appending(path: "Scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        for name in ["install.sh", "uninstall.sh", "lib.sh"] {
            try FileManager.default.copyItem(at: scriptsDir.appending(path: name), to: scripts.appending(path: name))
        }

        let contents = repo.appending(path: "dist/Resolute.app/Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appending(path: "Helpers"), withIntermediateDirectories: true)

        let info: [String: Any] = [
            "CFBundleIdentifier": fakeBundleID,
            "CFBundleShortVersionString": version,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))

        let binary = """
        #!/bin/sh
        echo "Resolute $*" >> "$CALLS_LOG"
        if [ "$1" = "--unregister-login-item" ]; then
          echo "Launch at Login is off."
        fi
        """
        let binaryPath = contents.appending(path: "MacOS/Resolute")
        try Data(binary.utf8).write(to: binaryPath)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryPath.path)

        let cliPath = contents.appending(path: "Helpers/resolute")
        try Data("#!/bin/sh\necho \"fake resolute cli $*\"\n".utf8).write(to: cliPath)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliPath.path)

        return repo
    }

    /// A bin directory with stand-ins for `osascript`, `open` and `defaults`, meant to be
    /// put ahead of the real ones on PATH. Each appends its name and arguments to
    /// CALLS_LOG and never calls the real tool. `osascript` answers the is-running query
    /// from RUNNING_FILE ("true" or "false") and, when asked to quit and QUITS_FILE says
    /// "yes", sets RUNNING_FILE to "false" so the poll in quit_and_wait sees it stop.
    private static func makeStubBin(in folder: URL) throws -> URL {
        let bin = folder.appending(path: "stubbin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)

        let osascript = """
        #!/bin/sh
        echo "osascript $*" >> "$CALLS_LOG"
        case "$*" in
          *"to quit"*)
            if [ "$(cat "$QUITS_FILE" 2>/dev/null)" = "yes" ]; then
              echo "false" > "$RUNNING_FILE"
            fi
            exit 0
            ;;
        esac
        cat "$RUNNING_FILE"
        """
        let open = """
        #!/bin/sh
        echo "open $*" >> "$CALLS_LOG"
        """
        let defaultsStub = """
        #!/bin/sh
        echo "defaults $*" >> "$CALLS_LOG"
        """

        for (name, body) in ["osascript": osascript, "open": open, "defaults": defaultsStub] {
            let url = bin.appending(path: name)
            try Data(body.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return bin
    }

    /// A sandbox for install.sh/uninstall.sh: `makeFakeRepo` plus `makeStubBin` ahead of
    /// the real tools on PATH, fake RESOLUTE_APP_DIR/RESOLUTE_BIN_DIR folders, the fake
    /// bundle ID, and short timeouts, all as an environment ready for `run(_:_:env:)`.
    private static func makeSandbox(
        in folder: URL, running: Bool, quitsWhenAsked: Bool = true, version: String = "0.3.0"
    ) throws -> (repo: URL, appDir: URL, binDir: URL, callsLog: URL, env: [String: String]) {
        let repo = try makeFakeRepo(in: folder, version: version)
        let stubBin = try makeStubBin(in: folder)
        let appDir = folder.appending(path: "Applications")
        let binDir = folder.appending(path: "bin")
        try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)

        let callsLog = folder.appending(path: "calls.log")
        let runningFile = folder.appending(path: "running")
        let quitsFile = folder.appending(path: "quits")
        try Data().write(to: callsLog)
        try Data((running ? "true" : "false").utf8).write(to: runningFile)
        try Data((quitsWhenAsked ? "yes" : "no").utf8).write(to: quitsFile)

        var path = stubBin.path
        if let existing = ProcessInfo.processInfo.environment["PATH"] { path += ":\(existing)" }
        let env = [
            "PATH": path,
            "CALLS_LOG": callsLog.path,
            "RUNNING_FILE": runningFile.path,
            "QUITS_FILE": quitsFile.path,
            "RESOLUTE_APP_DIR": appDir.path,
            "RESOLUTE_BIN_DIR": binDir.path,
            "RESOLUTE_BUNDLE_ID": fakeBundleID,
            "RESOLUTE_QUIT_TIMEOUT": "1",
            "RESOLUTE_QUIT_POLL_INTERVAL": "0.05",
            "RESOLUTE_UNREGISTER_TIMEOUT": "2",
        ]
        return (repo, appDir, binDir, callsLog, env)
    }

    /// The non-blank lines `makeStubBin`'s stand-ins and the fake Resolute binary
    /// recorded, in the order they were called.
    private static func calls(_ log: URL) throws -> [String] {
        try String(contentsOf: log, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    @Test func installCopiesLinksAndOpensTheAppLastAfterTheQuitCheck() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/install.sh").path], env: sandbox.env)
        #expect(result.status == 0, "\(result.output)")

        let installedApp = sandbox.appDir.appending(path: "Resolute.app")
        #expect(FileManager.default.fileExists(atPath: installedApp.appending(path: "Contents/Info.plist").path))
        let link = sandbox.binDir.appending(path: "resolute")
        let target = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        #expect(target == installedApp.appending(path: "Contents/Helpers/resolute").path)

        let calls = try Self.calls(sandbox.callsLog)
        let quitCheckIndex = try #require(calls.firstIndex { $0.hasPrefix("osascript") })
        let openIndex = try #require(calls.firstIndex { $0.hasPrefix("open ") })
        #expect(quitCheckIndex < openIndex)
        #expect(openIndex == calls.count - 1, "open should be the last call: \(calls)")
        #expect(calls[openIndex].contains(installedApp.path))
    }

    @Test func installReplacesAnExistingCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)

        let installedApp = sandbox.appDir.appending(path: "Resolute.app")
        try FileManager.default.createDirectory(at: installedApp.appending(path: "Contents"), withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: installedApp.appending(path: "Contents/marker"))

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/install.sh").path], env: sandbox.env)
        #expect(result.status == 0, "\(result.output)")

        #expect(!FileManager.default.fileExists(atPath: installedApp.appending(path: "Contents/marker").path))
        let plist = try String(contentsOf: installedApp.appending(path: "Contents/Info.plist"), encoding: .utf8)
        #expect(plist.contains("0.3.0"))
    }

    @Test func failedCopyPreservesTheWorkingInstallation() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: true)
        let installed = sandbox.appDir.appending(path: "Resolute.app")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data("working copy".utf8).write(to: installed.appending(path: "marker"))
        let ditto = folder.appending(path: "stubbin/ditto")
        try Data("#!/bin/sh\necho 'copy failed: disk full' >&2\nexit 1\n".utf8).write(to: ditto)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ditto.path)
        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/install.sh").path], env: sandbox.env)
        #expect(result.status != 0)
        #expect(try String(contentsOf: installed.appending(path: "marker"), encoding: .utf8) == "working copy")
        #expect(!(try Self.calls(sandbox.callsLog)).contains { $0.contains("to quit") || $0.hasPrefix("open ") })
    }

    @Test(arguments: [false, true]) func installPreservesAnUnrelatedCLI(symlink: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        let command = sandbox.binDir.appending(path: "resolute")
        let other = folder.appending(path: "other-tool")
        try Data("other tool".utf8).write(to: other)
        if symlink {
            try FileManager.default.createSymbolicLink(at: command, withDestinationURL: other)
        } else {
            try Data("other tool".utf8).write(to: command)
        }
        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/install.sh").path], env: sandbox.env)
        #expect(result.status == 0)
        #expect(try String(contentsOf: command, encoding: .utf8) == "other tool")
        #expect(result.output.contains("Kept the existing"))
    }

    @Test func uninstallLeavesALinkToAnotherResoluteInstallation() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        let command = sandbox.binDir.appending(path: "resolute")
        let other = folder.appending(path: "Another/Resolute.app/Contents/Helpers/resolute")
        try FileManager.default.createSymbolicLink(at: command, withDestinationURL: other)
        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: sandbox.env)
        #expect(result.status == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: command.path) == other.path)
    }

    @Test func installStopsAndChangesNothingWhenTheAppNeverQuits() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: true, quitsWhenAsked: false)

        let installedApp = sandbox.appDir.appending(path: "Resolute.app")
        try FileManager.default.createDirectory(at: installedApp.appending(path: "Contents"), withIntermediateDirectories: true)
        try Data("previous".utf8).write(to: installedApp.appending(path: "Contents/marker"))

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/install.sh").path], env: sandbox.env)
        #expect(result.status == 1)
        #expect(result.output.contains("Resolute is still running"))

        #expect(try String(contentsOf: installedApp.appending(path: "Contents/marker"), encoding: .utf8) == "previous")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: sandbox.binDir.appending(path: "resolute").path)) == nil)
        let calls = try Self.calls(sandbox.callsLog)
        #expect(!calls.contains { $0.hasPrefix("open ") })
    }

    @Test func uninstallQuitsTurnsOffLoginItemThenRemovesThenDeletesPreferences() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: true, quitsWhenAsked: true)

        let installedApp = sandbox.appDir.appending(path: "Resolute.app")
        try FileManager.default.copyItem(at: sandbox.repo.appending(path: "dist/Resolute.app"), to: installedApp)
        let link = sandbox.binDir.appending(path: "resolute")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: installedApp.appending(path: "Contents/Helpers/resolute"))

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: sandbox.env)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Removed Resolute."))

        #expect(!FileManager.default.fileExists(atPath: installedApp.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil)

        let calls = try Self.calls(sandbox.callsLog)
        let quitIndex = try #require(calls.firstIndex { $0.hasPrefix("osascript") && $0.contains("to quit") })
        let loginItemIndex = try #require(calls.firstIndex { $0.hasPrefix("Resolute --unregister-login-item") })
        let defaultsIndex = try #require(calls.firstIndex { $0.hasPrefix("defaults delete") })
        #expect(quitIndex < loginItemIndex)
        #expect(loginItemIndex < defaultsIndex)
        #expect(calls[defaultsIndex].contains(Self.fakeBundleID))
    }

    @Test func uninstallLeavesAResoluteLinkThatPointsSomewhereElse() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)

        let installedApp = sandbox.appDir.appending(path: "Resolute.app")
        try FileManager.default.copyItem(at: sandbox.repo.appending(path: "dist/Resolute.app"), to: installedApp)
        let link = sandbox.binDir.appending(path: "resolute")
        let elsewhere = folder.appending(path: "elsewhere")
        try Data("elsewhere".utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: sandbox.env)
        #expect(result.status == 0, "\(result.output)")

        #expect(!FileManager.default.fileExists(atPath: installedApp.path))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == elsewhere.path)
    }

    @Test func uninstallOfAnAppThatIsNotInstalledStillSucceeds() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: sandbox.env)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Removed Resolute."))

        let calls = try Self.calls(sandbox.callsLog)
        #expect(!calls.contains { $0.hasPrefix("Resolute --unregister-login-item") })
    }

    /// The link's target is compared as text when uninstalling, so the folder has to read
    /// the same however it was typed: with a slash at its end the link was left dangling.
    @Test(arguments: ["/", "//"]) func uninstallFindsTheLinkOfAnInstallWhoseFolderEndedInASlash(ending: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        var typed = sandbox.env
        typed["RESOLUTE_APP_DIR"] = sandbox.appDir.path + ending
        typed["RESOLUTE_BIN_DIR"] = sandbox.binDir.path + ending

        let installed = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/install.sh").path], env: typed)
        #expect(installed.status == 0, "\(installed.output)")
        let link = sandbox.binDir.appending(path: "resolute")
        let app = sandbox.appDir.appending(path: "Resolute.app")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == app.appending(path: "Contents/Helpers/resolute").path)

        let removed = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: sandbox.env)
        #expect(removed.status == 0, "\(removed.output)")
        #expect(!FileManager.default.fileExists(atPath: app.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil, "the link was left dangling")
    }

    /// A link made by an install from before the folder was tidied still names it with the
    /// slash, and is this installation's all the same.
    @Test func uninstallRemovesALinkWhoseTargetWasWrittenWithADoubledSlash() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        let app = sandbox.appDir.appending(path: "Resolute.app")
        try FileManager.default.copyItem(at: sandbox.repo.appending(path: "dist/Resolute.app"), to: app)
        let link = sandbox.binDir.appending(path: "resolute")
        try FileManager.default.createSymbolicLink(
            atPath: link.path, withDestinationPath: sandbox.appDir.path + "//Resolute.app/Contents/Helpers/resolute")

        let removed = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: sandbox.env)
        #expect(removed.status == 0, "\(removed.output)")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil, "the link was left dangling")
    }

    /// A relative folder means the same place to both scripts: counted from where the person
    /// runs them, not from the repository install.sh moves into.
    @Test func aRelativeFolderIsCountedFromWhereTheScriptsAreRun() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        let caller = folder.appending(path: "somewhere else")
        try FileManager.default.createDirectory(at: caller, withIntermediateDirectories: true)
        var typed = sandbox.env
        typed["RESOLUTE_APP_DIR"] = "Apps"
        typed["RESOLUTE_BIN_DIR"] = "./tools/"
        try FileManager.default.createDirectory(at: caller.appending(path: "tools"), withIntermediateDirectories: true)
        let from = { (script: String) in "cd \(Self.shellQuote(caller.path)) && exec /bin/bash \(Self.shellQuote(sandbox.repo.appending(path: "Scripts/\(script)").path))" }

        let installed = try Self.run("/bin/bash", ["-c", from("install.sh")], env: typed)
        #expect(installed.status == 0, "\(installed.output)")
        let app = caller.appending(path: "Apps/Resolute.app")
        #expect(FileManager.default.fileExists(atPath: app.appending(path: "Contents/Info.plist").path), "\(installed.output)")
        #expect(!FileManager.default.fileExists(atPath: sandbox.repo.appending(path: "Apps").path))
        let link = caller.appending(path: "tools/resolute")
        // The folder is named as the shell names it (/var is /private/var there), not resolved.
        let target = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        #expect(target.hasPrefix("/") && target.hasSuffix("/somewhere else/Apps/Resolute.app/Contents/Helpers/resolute"))
        #expect(!target.contains("//") && !target.contains("/./"))

        let removed = try Self.run("/bin/bash", ["-c", from("uninstall.sh")], env: typed)
        #expect(removed.status == 0, "\(removed.output)")
        #expect(!FileManager.default.fileExists(atPath: app.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil, "the link was left dangling")
    }

    /// Presets and History are the person's own and stay, so uninstalling says where they
    /// are; the only folder it used to name was the one in /Library.
    @Test func uninstallSaysWhichOfThePersonsFilesItLeft() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        let home = folder.appending(path: "home")
        let support = home.appending(path: "Library/Application Support/Resolute")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: support.appending(path: "presets.json"))
        var env = sandbox.env
        env["HOME"] = home.path

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: env)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Your presets and History in \(support.path) are untouched too."))
        #expect(result.output.contains("rm -rf \"\(support.path)\""))
        #expect(FileManager.default.fileExists(atPath: support.appending(path: "presets.json").path))
    }

    @Test func uninstallNamesNoFolderOfThePersonsWhenThereIsNone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sandbox = try Self.makeSandbox(in: folder, running: false)
        let home = folder.appending(path: "home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var env = sandbox.env
        env["HOME"] = home.path

        let result = try Self.run("/bin/bash", [sandbox.repo.appending(path: "Scripts/uninstall.sh").path], env: env)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Custom resolution overrides in /Library/Displays"))
        #expect(!result.output.contains("presets"))
    }

    // MARK: - Checkouts

    /// Git for the checkouts these tests make, kept apart from the person's own settings.
    private static let gitEnvironment = [
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "Script Tests",
        "GIT_AUTHOR_EMAIL": "tests@example.com",
        "GIT_COMMITTER_NAME": "Script Tests",
        "GIT_COMMITTER_EMAIL": "tests@example.com",
    ]

    private static func git(_ arguments: [String], in directory: URL) throws {
        let result = try run("/usr/bin/git", ["-C", directory.path] + arguments, env: gitEnvironment)
        try #require(result.status == 0, "git \(arguments.joined(separator: " ")):\n\(result.output)")
    }

    private static func commit(_ message: String, in checkout: URL) throws {
        try git(["add", "--all"], in: checkout)
        try git(["commit", "--quiet", "--message", message], in: checkout)
    }

    /// A checkout as a release needs it: two commits on `main`, pushed to the bare
    /// repository beside it, with a changelog whose newest section is `heading`.
    private static func makeCheckout(in folder: URL, heading: String = "## 9.9.9 — 2026-12-12") throws -> URL {
        let origin = folder.appending(path: "origin.git")
        let checkout = folder.appending(path: "checkout")
        try FileManager.default.createDirectory(at: checkout.appending(path: "Sources/ResoluteKit"), withIntermediateDirectories: true)
        try git(["init", "--quiet", "--bare", "--initial-branch", "main", origin.path], in: folder)
        try git(["init", "--quiet", "--initial-branch", "main"], in: checkout)
        try Data(#"public enum ResoluteVersion { public static let string = "9.9.9" }\#n"#.utf8)
            .write(to: checkout.appending(path: "Sources/ResoluteKit/Version.swift"))
        try commit("Start", in: checkout)
        try Data("# Changelog\n\n\(heading)\n\n### Added\n\n- Everything.\n\n## 9.9.8 — 2026-12-01\n\n- Less.\n".utf8)
            .write(to: checkout.appending(path: "CHANGELOG.md"))
        try commit("Write the changelog", in: checkout)
        try git(["remote", "add", "origin", origin.path], in: checkout)
        try git(["push", "--quiet", "--set-upstream", "origin", "main"], in: checkout)
        return checkout
    }

    /// Sources lib.sh in `directory` and runs `command` there.
    private static func runLibrary(_ command: String, in directory: URL) throws -> (status: Int32, output: String) {
        let script = "cd \(shellQuote(directory.path)) && source \(shellQuote(libPath)) && \(command)"
        return try run("/bin/bash", ["-c", script], env: gitEnvironment)
    }

    /// The build number is the number of commits, which only a full clone of its own can count.
    @Test func countsTheCommitsOnlyWhereItCan() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let checkout = try Self.makeCheckout(in: folder)

        let counted = try Self.runLibrary("build_number", in: checkout)
        #expect(counted.status == 0 && counted.output == "2\n", "\(counted.output)")

        // As CI checks out: one commit of the two.
        let shallow = folder.appending(path: "shallow")
        try Self.git(["clone", "--quiet", "--depth", "1", "file://" + folder.appending(path: "origin.git").path, shallow.path], in: folder)
        let uncounted = try Self.runLibrary("build_number", in: shallow)
        #expect(uncounted.status != 0 && uncounted.output.isEmpty, "\(uncounted.output)")

        // A source archive, also when it was unpacked inside some other checkout.
        let archive = checkout.appending(path: "unpacked")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let inside = try Self.runLibrary("build_number", in: archive)
        #expect(inside.status != 0 && inside.output.isEmpty, "\(inside.output)")
        let outside = folder.appending(path: "plain")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let plain = try Self.runLibrary("build_number", in: outside)
        #expect(plain.status != 0 && plain.output.isEmpty, "\(plain.output)")
    }
}
