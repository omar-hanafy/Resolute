import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ResoluteApp
@testable import ResoluteKit

/// Stands in for `SMAppService`, so no test registers or unregisters the real app.
@MainActor
final class FakeLoginItem: LoginItemControlling {
    var state: LaunchAtLoginState
    private let failure: (any Error)?
    private(set) var unregisterCount = 0

    init(_ state: LaunchAtLoginState, failure: (any Error)? = nil) {
        self.state = state
        self.failure = failure
    }

    func unregister() throws {
        unregisterCount += 1
        if let failure { throw failure }
        state = .disabled
    }
}

@MainActor
@Suite struct DiagnosticsTests {
    /// These used to start the menu-bar app instead of saying what went wrong.
    @Test(arguments: [
        ["--details"], ["--verison"], ["--dump-menus"], ["--version", "--bogus"], ["--details", "--version"],
        ["--only", "ds."], ["--appearance", "dark"],
    ])
    func refusesWhatItDoesNotKnow(_ arguments: [String]) {
        #expect(Diagnostics.run(["Resolute"] + arguments, loginItem: FakeLoginItem(.enabled)) == 64)
    }

    /// LaunchServices and Xcode pass single-dash arguments, and their values, to a normal launch.
    @Test(arguments: [[], ["-NSDocumentRevisionsDebugMode", "YES"], ["-ApplePersistenceIgnoreState", "YES"]])
    func startsNormallyWithSingleDashArguments(_ arguments: [String]) {
        #expect(Diagnostics.run(["Resolute"] + arguments, loginItem: FakeLoginItem(.enabled)) == nil)
    }

    @Test(arguments: [
        ["--version"], ["--dump-menu", "--details"], ["--details", "--dump-menu-model"],
        ["--render-editor", "editor.png"], ["-NSDocumentRevisionsDebugMode", "YES", "--dump-menu"],
        ["--unregister-login-item"], ["--render-gallery", "out"], ["--list-gallery"],
        ["--render-gallery", "out", "--only", "ds.,panel.", "--appearance", "dark"],
    ])
    func acceptsWhatItKnows(_ arguments: [String]) {
        #expect(!Diagnostics.isMisused(["Resolute"] + arguments))
    }

    // MARK: - Launch at Login

    /// What uninstall.sh runs, so a removed app leaves no login item behind.
    @Test(arguments: [LaunchAtLoginState.enabled, .requiresApproval])
    func turnsLaunchAtLoginOff(_ state: LaunchAtLoginState) {
        let loginItem = FakeLoginItem(state)
        #expect(Diagnostics.run(["Resolute", "--unregister-login-item"], loginItem: loginItem) == 0)
        #expect(loginItem.unregisterCount == 1)
    }

    /// Off already, or outside an app bundle, where macOS has no login item for it.
    @Test(arguments: [LaunchAtLoginState.disabled, .unavailable])
    func leavesLaunchAtLoginAloneWhenThereIsNothingToTurnOff(_ state: LaunchAtLoginState) {
        let loginItem = FakeLoginItem(state)
        #expect(Diagnostics.run(["Resolute", "--unregister-login-item"], loginItem: loginItem) == 0)
        #expect(loginItem.unregisterCount == 0)
    }

    @Test func failsWhenLaunchAtLoginCannotBeTurnedOff() {
        let loginItem = FakeLoginItem(.enabled, failure: CocoaError(.featureUnsupported))
        #expect(Diagnostics.run(["Resolute", "--unregister-login-item"], loginItem: loginItem) == 1)
        #expect(loginItem.unregisterCount == 1)
    }
}

/// Rendering the gallery, with the capture itself stood in for: no window is shown and
/// nothing is written.
@MainActor
@Suite struct GalleryRenderingTests {
    @MainActor
    final class Captures {
        var files: [String] = []
    }

    let captures = Captures()
    let folder = URL(filePath: "/nonexistent/gallery", directoryHint: .isDirectory)
    let scenes = ["one", "two", "three"].map { id in
        GalleryScene(id: id, title: id, size: CGSize(width: 40, height: 20)) { Color.clear }
    }

    func render(_ status: @escaping (String) -> Int32) -> Int32 {
        let captures = captures
        return GalleryRenderer.capture(scenes, into: folder, appearances: GalleryRenderer.Appearance.allCases) { _, url in
            captures.files.append(url.lastPathComponent)
            return status(url.lastPathComponent)
        }
    }

    @Test func rendersEverySceneInBothAppearances() {
        #expect(render { _ in 0 } == 0)
        #expect(captures.files == [
            "one.light.png", "one.dark.png", "two.light.png", "two.dark.png", "three.light.png", "three.dark.png",
        ])
    }

    /// A scene that can't be captured doesn't stop the others.
    @Test func goesOnAfterASceneThatFails() {
        #expect(render { $0 == "one.dark.png" ? 1 : 0 } == 1)
        #expect(captures.files.count == 6)
    }

    /// Without Screen Recording every capture fails. The renderer used to try all of them,
    /// each after its wait, printing the system's error every time and never naming the
    /// permission.
    @Test func stopsAtOnceWithoutScreenRecording() {
        #expect(render { _ in WindowCapture.noPermission } == WindowCapture.noPermission)
        #expect(captures.files == ["one.light.png"])
    }

    @Test func aFailedCaptureIsThePermissionsOnlyWhenMacOSSaysItIsMissing() {
        #expect(WindowCapture.failureStatus(1, hasPermission: false) == WindowCapture.noPermission)
        #expect(WindowCapture.failureStatus(1, hasPermission: true) == 1)
        #expect(WindowCapture.failureStatus(0, hasPermission: false) == 0)
        #expect(WindowCapture.noPermission != 0)
        #expect(WindowCapture.permissionMessage.contains("Screen Recording"))
        #expect(WindowCapture.permissionMessage.contains("System Settings › Privacy & Security"))
    }
}
