import CoreGraphics
import Foundation
import Testing
@testable import ResoluteKit

/// Which display gets the switch a setup asked for, and when it is left.
@Suite struct SharpScalingSwitchTests {
    typealias Candidate = SharpScalingSwitch.Candidate

    static let sizes = SharpFixture.designSizes
    static let native = SharpSize(width: 2560, height: 1440)

    /// A monitor that offers the sharp sizes: mode 1 is 2560 × 1440 at 1×, mode 4 is
    /// 1920 × 1080 at 1×, mode 108 the sharp 2560 × 1440 and mode 90 a hidden mode.
    func monitor(id: CGDirectDisplayID = 7, serial: UInt32 = 0, current: Int32? = 1) -> Display {
        var display = SharpFixture.monitor(sharp: Self.sizes)
        display.id = id
        display.serialNumber = serial
        display.currentModeID = current
        return display
    }

    /// The user who asks in these tests, and the one whose Resolute decides.
    static let user: UInt32 = 501

    /// The record of a setup in which `user` asked `asked` to switch to the sharp 2560 × 1440.
    func record(askedOf asked: Display?, switchTo: SharpSize? = native, by user: UInt32 = user) -> SharpScalingRecord {
        SharpScalingRecord(
            saved: SharpFixture.fixedDate, sizes: Self.sizes, added: Self.sizes, partners: [], offered: [],
            switchTo: switchTo, switchFrom: asked.flatMap { SharpScalingRecord.SwitchOrigin($0, user: user) },
            original: .init(source: .missing, backupDigest: nil, fingerprint: "")
        )
    }

    func decide(
        _ record: SharpScalingRecord, _ displays: [Candidate], history: [HistoryEntry] = [], user: UInt32 = user
    ) -> SharpScalingSwitch {
        SharpScalingSwitch.decide(for: record, among: displays, history: history, user: user)
    }

    @Test func switchesTheDisplayOnceItOffersTheSizesInTheModeItWasAskedIn() {
        let display = monitor()
        let record = record(askedOf: display)
        #expect(decide(record, [Candidate(display: display, isReady: false)]) == .wait)
        #expect(decide(record, [Candidate(display: display, isReady: true)]) == .make(on: 7))
        // Another refresh rate is the same mode as far as the switch goes, which keeps the rate.
        #expect(decide(record, [Candidate(display: monitor(current: 2), isReady: true)]) == .make(on: 7))
    }

    /// A display in a mirror set takes the mode the set needs. That is no choice of the
    /// person's to respect for good, and no moment to switch a display unasked.
    @Test func waitsWhileADisplayIsInAMirrorSet() {
        let record = record(askedOf: monitor())
        var mirrored = monitor()
        mirrored.isInMirrorSet = true
        #expect(decide(record, [Candidate(display: mirrored, isReady: true)]) == .wait)
        mirrored.currentModeID = 4
        #expect(decide(record, [Candidate(display: mirrored, isReady: true)]) == .wait)
        // Once mirroring is over, the mode it has then counts.
        #expect(decide(record, [Candidate(display: monitor(), isReady: true)]) == .make(on: 7))
        #expect(decide(record, [Candidate(display: monitor(current: 4), isReady: true)]) == .leave)
    }

    /// The override file is there for every user of the Mac, each with display settings and
    /// a Resolute of their own. Only the one who asked gets the switch.
    @Test func leavesASwitchAnotherUserAskedFor() {
        let display = monitor()
        let ready = [Candidate(display: display, isReady: true)]
        #expect(decide(record(askedOf: display, by: 502), ready) == .leave)
        #expect(decide(record(askedOf: display, by: 502), ready, user: 502) == .make(on: 7))
        // Left for good, also before the sizes are ready: it is not theirs to wait for.
        #expect(decide(record(askedOf: display, by: 502), [Candidate(display: display, isReady: false)]) == .leave)
        // By default the user is the one running this.
        let mine = SharpScalingRecord.SwitchOrigin.currentUser()
        #expect(SharpScalingSwitch.decide(for: record(askedOf: display, by: mine), among: ready) == .make(on: 7))
    }

    /// The person chose another mode since. Judged once the sizes are offered, since a
    /// display may be changed and changed back while they are on their way.
    @Test func leavesADisplayThatUsesAnotherModeByThen() {
        let record = record(askedOf: monitor())
        #expect(decide(record, [Candidate(display: monitor(current: 4), isReady: false)]) == .wait)
        #expect(decide(record, [Candidate(display: monitor(current: 4), isReady: true)]) == .leave)
        #expect(decide(record, [Candidate(display: monitor(current: 108), isReady: true)]) == .leave)
    }

    /// A hidden mode is on trial, or kept until logout at most; a mode macOS doesn't name
    /// may be one. Neither says what the display is meant to use.
    @Test func waitsWhileADisplayUsesAHiddenOrUnknownMode() {
        let record = record(askedOf: monitor())
        #expect(decide(record, [Candidate(display: monitor(current: 90), isReady: true)]) == .wait)
        #expect(decide(record, [Candidate(display: monitor(current: nil), isReady: true)]) == .wait)
        #expect(decide(record, [Candidate(display: monitor(current: 999), isReady: true)]) == .wait)
    }

    @Test func waitsForTheDisplayItWasAskedForByItsSerialNumber() {
        let asked = monitor(id: 8, serial: 222, current: 4)
        let record = record(askedOf: asked)
        let twin = Candidate(display: monitor(id: 7, serial: 111, current: 4), isReady: true)
        // Only its twin is connected, in the very mode it was asked in.
        #expect(decide(record, [twin]) == .wait)
        #expect(decide(record, [twin, Candidate(display: asked, isReady: true)]) == .make(on: 8))
        #expect(decide(record, [twin, Candidate(display: monitor(id: 8, serial: 222, current: 1), isReady: true)]) == .leave)
    }

    /// Displays that report no serial number, or the same one, are told apart by the mode
    /// the switch was asked in, and not at all when both still use it.
    @Test func doesNotGuessAmongDisplaysItCantTellApart() {
        let record = record(askedOf: monitor(id: 8, current: 4))
        let asked = Candidate(display: monitor(id: 8, current: 4), isReady: true)
        #expect(decide(record, [Candidate(display: monitor(id: 7, current: 1), isReady: true), asked]) == .make(on: 8))
        #expect(decide(record, [Candidate(display: monitor(id: 7, current: 4), isReady: true), asked]) == .leave)
        // Also before the other one has read the file, and while it is in a hidden mode.
        #expect(decide(record, [Candidate(display: monitor(id: 7, current: 4), isReady: false), asked]) == .leave)
        #expect(decide(record, [Candidate(display: monitor(id: 7, current: 90), isReady: true), asked]) == .wait)
        // Neither uses it: left once both offer the sizes.
        let changed = Candidate(display: monitor(id: 8, current: 1), isReady: true)
        #expect(decide(record, [Candidate(display: monitor(id: 7, current: 1), isReady: false), changed]) == .wait)
        #expect(decide(record, [Candidate(display: monitor(id: 7, current: 1), isReady: true), changed]) == .leave)
    }

    @Test func leavesASwitchThatWasNotAskedForOrDoesNotSayOfWhat() {
        let ready = [Candidate(display: monitor(), isReady: true)]
        #expect(decide(record(askedOf: monitor(), switchTo: nil), ready) == .leave)
        #expect(decide(record(askedOf: nil), ready) == .leave)
    }

    @Test func waitsWhileNoDisplayOfTheSetupIsConnected() {
        #expect(decide(record(askedOf: monitor()), []) == .wait)
    }

    /// `resolute scaling on --switch`, run again after the reconnect, switches by itself and
    /// writes History. A display that was in one of the setup's sharp sizes since then, and
    /// is back in the mode it was asked in, was put there by the person.
    @Test func leavesADisplayThatHistorySaysWentSharpSince() throws {
        let display = monitor()
        let record = record(askedOf: display)
        let ready = [Candidate(display: display, isReady: true)]
        let sharp = try #require(display.modes.first { $0.modeID == 108 })
        func entry(to mode: DisplayMode, after seconds: TimeInterval, outcome: HistoryEntry.Outcome = .applied, on shown: Display? = nil) -> HistoryEntry {
            HistoryEntry(
                date: SharpFixture.fixedDate.addingTimeInterval(seconds), source: .terminal(app: nil),
                change: .mode(.init(display: shown ?? display, to: mode)), outcome: outcome
            )
        }
        #expect(decide(record, ready, history: [entry(to: sharp, after: 60)]) == .leave)
        // Not a switch from before the setup, one that failed, one to a 1× size, or another display's.
        #expect(decide(record, ready, history: [entry(to: sharp, after: -60)]) == .make(on: 7))
        #expect(decide(record, ready, history: [entry(to: sharp, after: 60, outcome: .failed(message: "no"))]) == .make(on: 7))
        let oneX = try #require(display.modes.first { $0.modeID == 4 })
        #expect(decide(record, ready, history: [entry(to: oneX, after: 60)]) == .make(on: 7))
        #expect(decide(record, ready, history: [entry(to: sharp, after: 60, on: monitor(id: 9, serial: 5))]) == .make(on: 7))
    }
}
