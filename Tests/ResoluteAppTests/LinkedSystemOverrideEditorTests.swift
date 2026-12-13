import Foundation
import Testing
@testable import ResoluteApp
@testable import ResoluteKit

/// The editor for a display whose only override is a file macOS ships as a hard link of
/// another, as it does for 59 displays on macOS 27.
@MainActor
@Suite struct LinkedSystemOverrideEditorTests {
    let display = Display(id: 9, name: "Apple Display", vendorID: 0x610, productID: 0xA007, currentModeID: nil, modes: [])

    @Test func startsFromApplesFile() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ResoluteAppTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = OverrideLocations.staged(at: root)
        let key = OverrideKey(display: display)
        let apples = locations.systemFile(for: key)
        try FileManager.default.createDirectory(at: apples.deletingLastPathComponent(), withIntermediateDirectories: true)
        let shipped = DisplayOverride(
            key: key, productName: "Apple Display", resolutions: [.hiDPI(width: 1440, height: 900, flags: .standard)], isNew: false
        )
        try shipped.propertyListData().write(to: apples)
        // A second name for the same file, as Apple's own folders have.
        try FileManager.default.linkItem(at: apples, to: apples.deletingLastPathComponent().appending(path: "DisplayProductID-a008"))

        let model = CustomResolutionsModel(
            service: StubDisplays([display]), store: OverrideStore(locations: locations),
            installer: OverrideInstaller(locations: locations, runner: ShellCommandRunner()), pinnedTo: key
        )
        #expect(model.readFailure == nil)
        #expect(model.source == .system)
        #expect(model.draft?.working.resolutions == shipped.resolutions)
        // Both tabs can edit: a resolution is added and a picture chosen on the same draft.
        #expect(model.add(.hiDPI(width: 1280, height: 800, flags: .standard)) == nil)
        #expect(model.choosePicture("studioDisplay"))
    }
}
