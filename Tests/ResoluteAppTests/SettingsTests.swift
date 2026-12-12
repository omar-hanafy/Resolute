import AppKit
import Foundation
import MachO
import Testing
@testable import ResoluteApp
@testable import ResoluteKit

@MainActor
@Suite struct SettingsPreferencesTests {
    let scratch = ScratchDefaults()

    @Test func commandLineAndAgentSettingsHaveTheDesignsDefaults() {
        let preferences = Preferences(defaults: scratch.defaults)
        #expect(preferences.commandLineHiddenModes == .ask)
        #expect(preferences.showsCommandLineChangesInPanel)
        #expect(!preferences.notifiesAgentChanges)
    }

    @Test func commandLineAndAgentSettingsAreKept() {
        let preferences = Preferences(defaults: scratch.defaults)
        preferences.commandLineHiddenModes = .refuse
        preferences.showsCommandLineChangesInPanel = false
        preferences.notifiesAgentChanges = true

        let reread = Preferences(defaults: scratch.defaults)
        #expect(reread.commandLineHiddenModes == .refuse)
        #expect(!reread.showsCommandLineChangesInPanel)
        #expect(reread.notifiesAgentChanges)
        #expect(scratch.defaults.string(forKey: "CommandLineHiddenModes") == "refuse")
    }

    @Test func anUnknownHiddenModeChoiceReadsAsAskMe() {
        scratch.defaults.set("always", forKey: "CommandLineHiddenModes")
        #expect(Preferences(defaults: scratch.defaults).commandLineHiddenModes == .ask)
    }

    @Test func theHiddenModeChoicesReadAsThePopUpListsThem() {
        #expect(CommandLineHiddenModes.allCases.map(\.title) == ["Ask me", "Don’t allow"])
    }

    /// The help under the pop-up says what the chosen option does.
    @Test func eachHiddenModeChoiceSaysWhatItDoes() {
        #expect(CommandLineHiddenModes.ask.help == "The display shows Keep or Revert; if nobody answers, it switches back.")
        #expect(CommandLineHiddenModes.refuse.help == "The command is turned away before it changes anything.")
    }

    /// `mirror` and the commands that write overrides or Sharp Scaling take no `--json`.
    @Test func theJSONRowPromisesItOnlyForMostCommands() {
        #expect(CommandLineSettings.jsonHelp.hasPrefix("Most commands take --json"))
    }

    /// macOS lets people hide the menu bar item, and Resolute can't read whether they did,
    /// so the row says nothing of whether it shows.
    @Test func theMenuBarRowSaysNothingOfAStateItCantRead() {
        #expect(GeneralSettings.menuBarItemHelp == "macOS controls this in System Settings › Menu Bar.")
    }
}

/// The `resolute` link, read from and planned for a scratch folder; no script is ever run.
@MainActor
@Suite struct CommandLineToolTests {
    let root: URL
    let link: URL
    let app: URL
    let helper: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "ResoluteCLITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        link = root.appending(path: "bin/resolute")
        app = root.appending(path: "Applications/Resolute.app", directoryHint: .isDirectory)
        helper = app.appending(path: CommandLineTool.helperPath)
        try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: helper.path, contents: Data("#!/bin/sh\n".utf8))
        let info: [String: Any] = ["CFBundleShortVersionString": "0.4.0", "CFBundleIdentifier": "com.omarhanafy.Resolute.tests"]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appending(path: "Contents/Info.plist"))
    }

    var tool: CommandLineTool { CommandLineTool(link: link, bundled: helper) }

    @Test func nothingAtTheLinkIsNotInstalled() {
        #expect(tool.status() == .notInstalled)
    }

    @Test func withoutTheAppTheCommandIsUnavailable() {
        #expect(CommandLineTool(link: link, bundled: nil).status() == .unavailable)
    }

    /// Opened from its disk image or straight from a download, Resolute runs from a place
    /// that is gone after an eject or a restart. Install… used to link the command there, as
    /// root, and the link was left pointing at nothing.
    @Test func anAppThatWontStayWhereItIsHasNoCommandToLink() {
        for location in [CommandLineTool.AppLocation.translocated, .readOnlyVolume] {
            let temporary = CommandLineTool(link: link, bundled: helper, location: location)
            #expect(temporary.status() == .temporaryApp(location))
            #expect(temporary.installScript == nil)
        }
        #expect(CommandLineTool(link: link, bundled: helper, location: .lasting).installScript != nil)
        // Without an app there is still nothing to say but that.
        #expect(CommandLineTool(link: link, bundled: nil, location: .readOnlyVolume).status() == .unavailable)
    }

    /// The link a lasting Resolute made earlier is still shown, and can still be removed.
    @Test func aTemporaryAppStillShowsTheCommandAnotherResoluteInstalled() throws {
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: helper)
        let temporary = CommandLineTool(link: link, bundled: helper, location: .readOnlyVolume)
        #expect(temporary.status() == .installed(
            version: "0.4.0", detail: "\(link.path) → Resolute.app/Contents/Helpers/resolute"
        ))
        #expect(temporary.removeScript.contains("rm -f"))
    }

    @Test func tellsWhereAnAppRunsFrom() {
        typealias Location = CommandLineTool.AppLocation
        #expect(Location(appPath: "/Applications/Resolute.app", isOnReadOnlyVolume: false) == .lasting)
        #expect(Location(appPath: "/Users/sam/Downloads/Resolute.app", isOnReadOnlyVolume: false) == .lasting)
        #expect(Location(appPath: "/Volumes/Resolute 0.4.0/Resolute.app", isOnReadOnlyVolume: true) == .readOnlyVolume)
        let translocated = "/private/var/folders/zz/abc/T/AppTranslocation/0F6E7C1A-1111-2222-3333-444455556666/d/Resolute.app"
        #expect(Location(appPath: translocated, isOnReadOnlyVolume: true) == .translocated)
        #expect(Location(appPath: translocated, isOnReadOnlyVolume: false) == .translocated)
        // Only the folder macOS makes counts, not a name that looks like it.
        #expect(Location(appPath: "/Users/sam/AppTranslocationNotes/Resolute.app", isOnReadOnlyVolume: false) == .lasting)
        // The scratch app these tests made is on a disk that can be written.
        #expect(Location(appAt: app) == .lasting)
    }

    @MainActor
    @Test func theRowSaysWhyInstallIsNotOffered() {
        #expect(CommandLineToolRow.installHelp(.notInstalled) == "Links resolute into /usr/local/bin for Terminal, scripts and agents.")
        #expect(CommandLineToolRow.installHelp(.unavailable) == "Available when Resolute runs from its app in Applications.")
        #expect(CommandLineToolRow.installHelp(.temporaryApp(.readOnlyVolume))
            == "Available once Resolute is in Applications: this copy runs from a disk image.")
        #expect(CommandLineToolRow.installHelp(.temporaryApp(.translocated))
            == "Available once Resolute is in Applications: macOS runs this copy from a temporary place.")
    }

    @Test func aLinkToResolutesCommandIsInstalledWithThatAppsVersion() throws {
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: helper)
        #expect(tool.status() == .installed(
            version: "0.4.0", detail: "\(link.path) → Resolute.app/Contents/Helpers/resolute"
        ))
    }

    @Test func aLinkToAResoluteThatIsGoneCanBeReplaced() throws {
        try FileManager.default.createSymbolicLink(
            atPath: link.path, withDestinationPath: "/Applications/Gone/Resolute.app/Contents/Helpers/resolute"
        )
        #expect(tool.status() == .notInstalled)
    }

    @Test func anotherToolAtThePathIsLeftAlone() throws {
        FileManager.default.createFile(atPath: link.path, contents: Data("other".utf8))
        #expect(tool.status() == .occupied(path: link.path))

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/opt/homebrew/bin/resolute")
        #expect(tool.status() == .occupied(path: link.path))
    }

    @Test func theInstallScriptLinksTheAppsCommandAndRefusesToReplaceAnythingElse() throws {
        let script = try #require(tool.installScript)
        #expect(script.contains("ln -sfn '\(helper.path)' '\(link.path)'"))
        #expect(script.contains("mkdir -p '\(link.deletingLastPathComponent().path)'"))
        // A link to another app's command, or a file, makes the script stop before `ln`.
        #expect(script.contains("*/Contents/Helpers/resolute) ;;"))
        #expect(script.contains("elif [ -e '\(link.path)' ]; then"))
        let refusal = try #require(script.range(of: "Resolute left it alone."))
        let linking = try #require(script.range(of: "ln -sfn"))
        #expect(refusal.lowerBound < linking.lowerBound)
        #expect(script.hasPrefix("set -e"))
    }

    @Test func pathsAreQuotedForTheShell() throws {
        let odd = CommandLineTool(
            link: URL(filePath: "/usr/local/bin/resolute"),
            bundled: URL(filePath: "/Users/o'neil/My Apps/Resolute.app/Contents/Helpers/resolute")
        )
        let script = try #require(odd.installScript)
        #expect(script.contains(#"'/Users/o'\''neil/My Apps/Resolute.app/Contents/Helpers/resolute'"#))
    }

    @Test func withoutTheAppThereIsNothingToInstall() {
        #expect(CommandLineTool(link: link, bundled: nil).installScript == nil)
    }

    @Test func theRemoveScriptRemovesOnlyALinkToResolutesCommand() {
        let script = tool.removeScript
        #expect(script.contains("if [ -L '\(link.path)' ]; then"))
        #expect(script.contains("*/Contents/Helpers/resolute) rm -f '\(link.path)' ;;"))
        #expect(!script.contains("rm -rf"))
    }

    @Test func aFolderTheUserCanWriteNeedsNoAdministrator() {
        #expect(!tool.needsAdministrator())
        #expect(CommandLineTool(link: URL(filePath: "/System/resolute"), bundled: helper).needsAdministrator())
    }

    @Test func theDetailNamesTheAppNotItsFolder() {
        let detail = CommandLineTool.detail(
            link: URL(filePath: "/usr/local/bin/resolute"),
            target: URL(filePath: "/Applications/Resolute.app/Contents/Helpers/resolute")
        )
        #expect(detail == "/usr/local/bin/resolute → Resolute.app/Contents/Helpers/resolute")
    }
}

/// What the install and remove buttons ask the runner to do.
@MainActor
@Suite struct CommandLineToolModelTests {
    @MainActor
    final class RecordingRunner: CommandRunning, @unchecked Sendable {
        var runs: [(asAdministrator: Bool, prompt: String, script: String)] = []
        var asAdministrator = false
        var prompt = ""
        var failure: (any Error)?

        nonisolated func run(_ script: String) async throws {
            try await MainActor.run {
                runs.append((asAdministrator, prompt, script))
                if let failure { throw failure }
            }
        }
    }

    let runner = RecordingRunner()
    let errors = ShownErrors()

    func model(link: URL = URL(filePath: "/System/resolute")) -> CommandLineToolModel {
        let runner = runner
        let errors = errors
        return CommandLineToolModel(
            tool: CommandLineTool(link: link, bundled: URL(filePath: "/Applications/Resolute.app/Contents/Helpers/resolute")),
            runner: { asAdministrator, prompt in
                runner.asAdministrator = asAdministrator
                runner.prompt = prompt
                return runner
            },
            showError: { _, title in errors.titles.append(title) }
        )
    }

    @Test func installAsksForAnAdministratorWhereTheUserCantWrite() async throws {
        let model = model()
        await model.install()
        let run = try #require(runner.runs.first)
        #expect(run.asAdministrator)
        #expect(run.prompt == "Resolute wants to link the resolute command into /usr/local/bin.")
        #expect(run.script == model.tool.installScript)
        #expect(!model.isWorking)
    }

    @Test func uninstallRunsTheRemoveScript() async throws {
        let model = model()
        await model.uninstall()
        let run = try #require(runner.runs.first)
        #expect(run.prompt == "Resolute wants to remove the resolute command from /usr/local/bin.")
        #expect(run.script == model.tool.removeScript)
    }

    @Test func cancellingThePasswordDialogSaysNothing() async {
        runner.failure = ResoluteError.cancelled
        await model().install()
        #expect(errors.titles.isEmpty)
    }

    @Test func aFailureIsShown() async {
        runner.failure = ResoluteError.commandFailed(status: 1, message: "/usr/local/bin/resolute is not Resolute’s.")
        await model().install()
        #expect(errors.titles == ["The resolute command could not be installed"])
    }

    /// Install… is off for an app that won't stay where it is, and nothing runs even if asked.
    @Test func aTemporaryAppInstallsNothing() async {
        let runner = runner
        let model = CommandLineToolModel(
            tool: CommandLineTool(
                link: URL(filePath: "/System/resolute"),
                bundled: URL(filePath: "/Volumes/Resolute 0.4.0/Resolute.app/Contents/Helpers/resolute"),
                location: .readOnlyVolume
            ),
            runner: { _, _ in runner },
            showError: { _, _ in }
        )
        #expect(model.status == .temporaryApp(.readOnlyVolume))
        await model.install()
        #expect(runner.runs.isEmpty)
        #expect(!model.isWorking)
    }

    @Test func theGallerysFixedStatusRunsNothing() async {
        let model = CommandLineToolModel(status: .notInstalled)
        await model.install()
        model.refresh()
        #expect(model.status == .notInstalled)
    }
}

@Suite struct AboutInfoTests {
    @Test func namesTheMacOSReleases() {
        #expect(AboutInfo.systemName(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1)) == "macOS 27 Golden Gate")
        #expect(AboutInfo.systemName(OperatingSystemVersion(majorVersion: 15, minorVersion: 6, patchVersion: 0)) == "macOS 15 Sequoia")
        #expect(AboutInfo.systemName(OperatingSystemVersion(majorVersion: 28, minorVersion: 1, patchVersion: 0)) == "macOS 28.1")
    }

    @Test func namesTheArchitecturesTheAppRunsOn() {
        #expect(AboutInfo.architectureNames([Int(CPU_TYPE_ARM64), Int(CPU_TYPE_X86_64)]) == "Apple silicon and Intel")
        #expect(AboutInfo.architectureNames([Int(CPU_TYPE_ARM64)]) == "Apple silicon")
        #expect(AboutInfo.architectureNames([Int(CPU_TYPE_X86_64)]) == "Intel")
    }

    @Test func theVersionLineReadsAsFigmaWritesIt() {
        let info = AboutInfo(version: "0.4.0", system: "macOS 27 Golden Gate", architectures: "Apple silicon and Intel")
        #expect(info.versionLine == "Version 0.4.0 · macOS 27 Golden Gate · Apple silicon and Intel")
    }
}

@Suite struct AgentInstructionsTests {
    @Test func theInstructionsHaveTheCommandsTheJSONRuleAndTheHiddenModeRule() {
        let text = AgentInstructions.text
        for command in ["resolute displays --json", "resolute set", "resolute preset apply", "resolute history --json"] {
            #expect(text.contains(command))
        }
        #expect(text.contains("Every key is always present"))
        #expect(text.contains("only a person at the display can keep one"))
    }

    /// The commands listed take `--json`, all but `mirror`, which `resolute`'s own tests check.
    @Test func theInstructionsSayWhichCommandsTakeJSON() {
        #expect(AgentInstructions.text.contains("All of these but `mirror` take `--json`."))
        #expect(!AgentInstructions.text.contains("Every command takes"))
    }

    @Test func theSkillIsWrittenWhereClaudeCodeFindsIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ResoluteSkillTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let skill = ClaudeCodeSkill(skillsFolder: folder)
        #expect(!skill.isInstalled)
        try skill.install()
        #expect(skill.isInstalled)
        let written = try String(contentsOf: folder.appending(path: "resolute/SKILL.md"), encoding: .utf8)
        #expect(written.hasPrefix("---\nname: resolute\ndescription: "))
        #expect(written.contains(AgentInstructions.text))
    }
}
