import AppKit
import SwiftUI
import Testing
@testable import ResoluteApp
@testable import ResoluteKit

/// What the shortcut recorder does with each key pressed while it records.
@Suite struct ShortcutRecorderTests {
    let free: (KeyShortcut) -> String? = { _ in nil }

    func code(_ key: String) throws -> UInt16 {
        try #require(KeyShortcut.keyCodes[key])
    }

    @Test func recordsAKeyWithAModifier() throws {
        #expect(ShortcutCapture.handle(keyCode: try code("r"), modifierFlags: [.control, .option], conflict: free) == .record(.openPanel))
        let f5 = try #require(KeyShortcut(key: "f5", modifiers: [.command, .shift]))
        // Caps Lock and Fn don't count, and the order of the modifiers doesn't matter.
        #expect(ShortcutCapture.handle(keyCode: try code("f5"), modifierFlags: [.shift, .command, .capsLock, .function], conflict: free) == .record(f5))
    }

    @Test func escCancelsAndDeleteClears() throws {
        #expect(ShortcutCapture.handle(keyCode: try code("escape"), modifierFlags: [], conflict: free) == .cancel)
        #expect(ShortcutCapture.handle(keyCode: try code("delete"), modifierFlags: [], conflict: free) == .clear)
        #expect(ShortcutCapture.handle(keyCode: try code("forwarddelete"), modifierFlags: [.capsLock], conflict: free) == .clear)
        // With a modifier they are shortcuts like any other key.
        let commandDelete = try #require(KeyShortcut(key: "delete", modifiers: [.command]))
        #expect(ShortcutCapture.handle(keyCode: try code("delete"), modifierFlags: [.command], conflict: free) == .record(commandDelete))
    }

    @Test func refusesAKeyThatWouldTakeAwayTyping() throws {
        #expect(ShortcutCapture.handle(keyCode: try code("a"), modifierFlags: [], conflict: free) == .refuse(ShortcutCapture.needsModifier))
        #expect(ShortcutCapture.handle(keyCode: try code("a"), modifierFlags: [.shift], conflict: free) == .refuse(ShortcutCapture.needsModifier))
        // 0x3F is Fn, which Resolute can't register.
        #expect(ShortcutCapture.handle(keyCode: 0x3F, modifierFlags: [.command], conflict: free) == .refuse(ShortcutCapture.unsupportedKey))
    }

    @Test func refusesAShortcutSomethingElseHas() throws {
        let taken: (KeyShortcut) -> String? = { $0 == .openPanel ? "⌃⌥R already opens the panel." : nil }
        #expect(ShortcutCapture.handle(keyCode: try code("r"), modifierFlags: [.control, .option], conflict: taken) == .refuse("⌃⌥R already opens the panel."))
        #expect(ShortcutCapture.handle(keyCode: try code("t"), modifierFlags: [.control, .option], conflict: taken) != .refuse("⌃⌥R already opens the panel."))
    }

    @Test func saysTheShortcutInWordsForVoiceOver() throws {
        #expect(KeyShortcut.openPanel.spokenText == "Control-Option-R")
        #expect(try #require(KeyShortcut(key: "left", modifiers: [.command, .shift])).spokenText == "Shift-Command-Left Arrow")
    }
}

/// What a recorder's shortcut became and how often its recording ended.
@MainActor
final class RecorderOutcome {
    var shortcut: KeyShortcut? = .openPanel
    var finishes = 0
}

/// The recorder in a window, as Settings › General shows it: recording ends when the window
/// closes or another window or app takes the keyboard, not only on a key or a click.
@MainActor
@Suite struct ShortcutRecorderWindowTests {
    let outcome = RecorderOutcome()

    /// A window that is never ordered in, holding a recorder that is already recording, and
    /// the view that takes its keys.
    func recordingWindow() async throws -> (window: NSWindow, catcher: KeyCatcherView) {
        let outcome = outcome
        let window = offscreenWindow()
        window.contentViewController = NSHostingController(rootView: ShortcutRecorder(
            shortcut: Binding(get: { outcome.shortcut }, set: { outcome.shortcut = $0 }),
            startsRecording: true,
            onFinish: { outcome.finishes += 1 }
        ))
        window.layoutIfNeeded()
        let catcher = try #require(Self.catcher(in: window.contentView))
        // The recorder takes the keyboard in main-actor work of its own.
        for _ in 0..<100 where window.firstResponder !== catcher {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(catcher.isActive)
        #expect(window.firstResponder === catcher)
        return (window, catcher)
    }

    static func catcher(in view: NSView?) -> KeyCatcherView? {
        guard let view else { return nil }
        if let catcher = view as? KeyCatcherView { return catcher }
        for subview in view.subviews {
            if let catcher = catcher(in: subview) { return catcher }
        }
        return nil
    }

    func keyDown(_ key: String, _ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        let keyCode = try #require(KeyShortcut.keyCodes[key])
        return try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode
        ))
    }

    /// Closing a window neither removes its views nor takes the keyboard from them, so the
    /// recorder used to stay recording, with every shortcut that works from anywhere paused,
    /// and took the next key pressed with ⌘ once the window was open again.
    @Test func closingTheWindowEndsRecording() async throws {
        let (window, catcher) = try await recordingWindow()
        window.close()
        #expect(!catcher.isActive)
        #expect(outcome.finishes == 1)
        #expect(window.firstResponder !== catcher)
        // Reopened, it is at rest: a key is not taken as the new shortcut.
        let controlOptionT = try keyDown("t", [.control, .option])
        #expect(!catcher.performKeyEquivalent(with: controlOptionT))
        #expect(outcome.shortcut == .openPanel)
    }

    /// Another window of Resolute's, an alert, the panel or another app coming to the front.
    @Test func losingTheKeyboardEndsRecording() async throws {
        let (window, catcher) = try await recordingWindow()
        // Only the recorder's own window counts.
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: offscreenWindow())
        #expect(catcher.isActive)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(!catcher.isActive)
        #expect(outcome.finishes == 1)
        #expect(window.firstResponder !== catcher)
        #expect(outcome.shortcut == .openPanel)
    }

    /// While it records, a key still becomes the shortcut and ends recording once.
    @Test func aKeyStillRecords() async throws {
        let (window, catcher) = try await recordingWindow()
        let controlOptionT = try keyDown("t", [.control, .option])
        #expect(catcher.performKeyEquivalent(with: controlOptionT))
        #expect(outcome.shortcut == KeyShortcut(key: "t", modifiers: [.control, .option]))
        #expect(outcome.finishes == 1)
        window.close()
        #expect(outcome.finishes == 1)
    }
}
