import Foundation
import ResoluteKit

/// When each display last connected while Resolute watched, by override file. A display that
/// connected after its sharp sizes were saved has read them, so a size it still doesn't
/// offer was skipped rather than not read yet. macOS doesn't say when a display connected,
/// so what Resolute saw is kept between launches: the page says the same after a relaunch.
///
/// The app keeps it in its user defaults; tests and the gallery keep it in memory.
@MainActor
final class SharpScalingConnectionLog {
    static let defaultsKey = "SharpScalingConnections"

    private let defaults: UserDefaults?
    /// Seconds since 1970 of the last connection, by override file.
    private var entries: [String: Double]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        entries = defaults?.dictionary(forKey: Self.defaultsKey) as? [String: Double] ?? [:]
    }

    /// When `key`'s display last connected; nil when Resolute has not seen it connect.
    func lastConnection(of key: OverrideKey) -> Date? {
        entries[key.relativePath].map { Date(timeIntervalSince1970: $0) }
    }

    func noteConnection(of key: OverrideKey, at date: Date) {
        entries[key.relativePath] = date.timeIntervalSince1970
        defaults?.set(entries, forKey: Self.defaultsKey)
    }

    /// Forgets `key`'s last connection: it was before the file that is there now.
    func forgetConnection(of key: OverrideKey) {
        guard entries.removeValue(forKey: key.relativePath) != nil else { return }
        defaults?.set(entries, forKey: Self.defaultsKey)
    }
}
