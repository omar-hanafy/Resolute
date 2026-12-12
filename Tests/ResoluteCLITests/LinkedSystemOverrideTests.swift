import Foundation
import ResoluteKit
import Testing
@testable import resolute

/// The commands against a file macOS ships as a hard link of another, as it does for 59
/// displays on macOS 27 (TVs, Apple's own displays and more). Each one starts from Apple's
/// file, so each must read it.
@Suite struct LinkedSystemOverrideTests {
    let builtIn = OverrideKey(vendorID: 0x610, productID: 0xA050)

    /// Gives `file` a second name beside it, as Apple's folders have.
    func link(_ file: URL, as name: String) throws {
        try FileManager.default.linkItem(at: file, to: file.deletingLastPathComponent().appending(path: name))
    }

    /// A staged root whose Apple file for the built-in panel has a second name.
    func stagedRootWithApplesLinkedFile() throws -> (root: URL, arguments: [String]) {
        let root = try stagedRootWithApplesFile()
        try link(OverrideLocations.staged(at: root).systemFile(for: builtIn), as: "DisplayProductID-a051")
        return (root, ["--root", root.path(percentEncoded: false)])
    }

    @Test func addsToACopyOfApplesFile() async throws {
        let (root, staged) = try stagedRootWithApplesLinkedFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let added = try await resolute(["overrides", "add", "1600x1000"] + staged).output
        #expect(added.hasPrefix("Added 1600 × 1000 HiDPI"))
        let store = OverrideStore(locations: .staged(at: root))
        let installed = try #require(try store.installedOverride(for: builtIn))
        // Apple's seven entries, the new one and its 1× partner; Apple's name came along.
        #expect(installed.resolutions.count == 9)
        #expect(installed.productName == "Color LCD")
        // Apple's file is as it was, under both of its names.
        #expect(try store.systemOverride(for: builtIn)?.resolutions.count == 7)
        #expect(try store.systemOverride(for: OverrideKey(vendorID: 0x610, productID: 0xA051))?.resolutions.count == 7)
    }

    @Test func showsApplesFile() async throws {
        let (root, staged) = try stagedRootWithApplesLinkedFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let output = try await resolute(["overrides", "show", "--json"] + staged).output
        let summary = try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        #expect(summary["source"] as? String == "system")
        #expect((summary["entries"] as? [[String: Any]])?.count == 7)
    }

    /// The hint after a removal asks Apple's file what it lists. A file it could not read
    /// would read as listing nothing, and the hint would suggest deleting Apple's entry.
    @Test func knowsWhatApplesFileListsWhenItSaysWhatStays() async throws {
        let (root, staged) = try stagedRootWithApplesLinkedFile()
        defer { try? FileManager.default.removeItem(at: root) }
        try await resolute(["overrides", "add", "1728x1117"] + staged)
        let removed = try await resolute(["overrides", "remove", "1728x1117"] + staged).output
        #expect(removed.contains("3456 × 2234 1× stays in the override: the file macOS ships lists it too."))
        #expect(!removed.contains("resolute overrides remove 3456x2234"))
    }

    @Test func doctorReportsApplesFileWithoutAProblem() async throws {
        let (root, staged) = try stagedRootWithApplesLinkedFile()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = try await resolute(["doctor"] + staged).output
        #expect(text.contains("   Override: none installed; macOS ships one with 7 entries, named “Color LCD”"))
        #expect(!text.contains("Could not read"))
        let json = try await resolute(["doctor", "--json"] + staged).output
        let report = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let override = try #require(((report["displays"] as? [[String: Any]])?.first)?["override"] as? [String: Any])
        #expect(override["source"] as? String == "system")
        #expect(override["entries"] as? Int == 7)
        #expect(override["problem"] is NSNull)
    }

    /// Sharp Scaling adds its sizes to a copy of Apple's file and takes the copy away again.
    @Test func sharpScalingStartsFromApplesFileAndLeavesItBehind() async throws {
        let root = try stagedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = ScalingSample.key
        let locations = OverrideLocations.staged(at: root)
        let apples = locations.systemFile(for: key)
        try FileManager.default.createDirectory(at: apples.deletingLastPathComponent(), withIntermediateDirectories: true)
        let contents: [String: Any] = [
            "DisplayProductName": "PA278QV", "DisplayVendorID": Int(key.vendorID), "DisplayProductID": Int(key.productID), "IOGFlags": 4,
        ]
        try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0).write(to: apples)
        try link(apples, as: "DisplayProductID-27c5")
        let staged = ["-d", "ASUS", "--root", root.path(percentEncoded: false)]
        let store = OverrideStore(locations: locations)

        let on = try await resolute(["scaling", "on", "--drawing-limit", "6144"] + staged, service: ScalingSample.service()).output
        #expect(on == "Added 5 sharp sizes. Reconnect the display or restart to use them.")
        let installed = try #require(try store.installedOverride(for: key))
        #expect(installed.productName == "PA278QV")
        #expect(try SharpScalingRecord(in: installed) != nil)

        let off = try await resolute(["scaling", "off"] + staged, service: ScalingSample.service()).output
        #expect(off == "Backed up the override file for ASUS PA278QV.\n"
            + "Removed the override file Sharp Scaling created. The sharp sizes go away after you reconnect the display or restart.")
        #expect(try store.installedOverride(for: key) == nil)
        #expect(try store.editableFile(for: key).source == .system)
    }
}
