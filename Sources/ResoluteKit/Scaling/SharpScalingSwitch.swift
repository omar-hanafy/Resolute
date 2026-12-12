import CoreGraphics
import Foundation

/// What becomes of the switch a setup asked for ("Switch to the sharp 2560 × 1440 when it's
/// ready") once displays offer its sizes. The switch is made once, for the user who asked, on
/// the display it was asked for, and never over a mode chosen since.
public enum SharpScalingSwitch: Hashable, Sendable {
    /// A connected display that shares the setup's override file, as identical displays do.
    public struct Candidate: Hashable, Sendable {
        public var display: Display
        /// Whether macOS has read the file for it and offers sharp sizes.
        public var isReady: Bool

        public init(display: Display, isReady: Bool) {
            self.display = display
            self.isReady = isReady
        }
    }

    /// Not yet: the display it was asked for is away or hasn't read the file, or a display
    /// uses a hidden mode or is in a mirror set. A hidden mode is on trial or kept until
    /// logout at most, and a mirrored display takes the mode its mirror set needs, so
    /// neither says anything about the mode the display is meant to use.
    case wait
    /// Never: the display uses another mode by now, or was in a sharp size since, so the
    /// person chose; or nothing tells which of several displays was meant; or another user
    /// asked; or the record doesn't say what the switch was asked for.
    case leave
    /// Now, on this display.
    case make(on: CGDirectDisplayID)

    /// Decides for `record`'s switch among `displays`, the connected displays that share its
    /// override file, for `user`, whose displays and History these are. `history` is History
    /// as it is now.
    public static func decide(
        for record: SharpScalingRecord, among displays: [Candidate], history: [HistoryEntry] = [],
        user: UInt32 = SharpScalingRecord.SwitchOrigin.currentUser()
    ) -> SharpScalingSwitch {
        guard record.switchTo != nil, let origin = record.switchFrom, origin.user == user else { return .leave }
        let named = displays.filter { origin.names($0.display) }
        guard !named.isEmpty else { return .wait }
        // `resolute scaling on --switch`, run again once the display is back, makes the switch
        // itself, and the app's log of its own switches doesn't know. History does.
        guard !named.contains(where: { hasGoneSharp($0.display, since: record, in: history) }) else { return .leave }
        guard named.allSatisfy({ $0.display.currentMode.map { $0.origin != .hidden } ?? false }) else { return .wait }
        // Nor is the mode of a display that mirrors another, or is mirrored, a choice of
        // its own, and a switch under a presentation is not one to make unasked.
        guard !named.contains(where: \.display.isInMirrorSet) else { return .wait }
        let unchanged = named.filter { $0.display.currentMode.map(origin.isShown(by:)) ?? false }
        switch unchanged.count {
        case 0:
            // Judged once macOS offers the sizes: a display may be changed and changed back
            // while its sizes are on their way.
            return named.allSatisfy(\.isReady) ? .leave : .wait
        case 1:
            return unchanged[0].isReady ? .make(on: unchanged[0].display.id) : .wait
        default:
            return .leave
        }
    }

    /// Whether History holds a switch of `display` to one of `record`'s sharp sizes, made
    /// since they were saved.
    static func hasGoneSharp(_ display: Display, since record: SharpScalingRecord, in history: [HistoryEntry]) -> Bool {
        history.contains { entry in
            guard entry.date > record.saved, entry.outcome.tookEffect, case .mode(let change) = entry.change else { return false }
            return change.display.isSameHardware(as: display) && change.to.isHiDPI
                && record.sizes.contains(SharpSize(width: change.to.width, height: change.to.height))
        }
    }
}
