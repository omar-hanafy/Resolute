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
        let controlDelete = try #require(KeyShortcut(key: "delete", modifiers: [.control]))
        #expect(ShortcutCapture.handle(keyCode: try code("delete"), modifierFlags: [.control], conflict: free) == .record(controlDelete))
    }

    /// ⌘W, ⌘Q, ⌘C and the like used to be recorded, and then opened the panel or applied a
    /// preset in every app instead of closing, quitting or copying there. The recorder takes
    /// every key while it records, so pressing ⌘W to close Settings was enough.
    @Test(arguments: ["q", "w", "c", "v", "x", "z", "a", "s", "1", ",", "delete", "tab", "space", "left", "return"])
    func refusesCommandAloneWhichBelongsToTheAppInFront(_ key: String) throws {
        let keyCode = try code(key)
        for modifiers: KeyShortcut.Modifiers in [[.command], [.command, .shift]] {
            let shortcut = try #require(KeyShortcut(key: key, modifiers: modifiers))
            #expect(shortcut.isAppCommand)
            #expect(ShortcutCapture.handle(keyCode: keyCode, modifierFlags: shortcut.modifierFlags, conflict: free)
                == .refuse(ShortcutCapture.appCommand(shortcut)))
        }
    }

    @Test func recordsCommandWithControlOrOptionOrOnAFunctionKey() throws {
        for (key, modifiers): (String, KeyShortcut.Modifiers) in [
            ("c", [.control, .command]), ("9", [.option, .command]), ("q", [.control, .option, .command]),
            ("f5", [.command]), ("f13", [.command, .shift]), ("r", [.control]), ("r", [.option, .shift]),
        ] {
            let shortcut = try #require(KeyShortcut(key: key, modifiers: modifiers))
            let keyCode = try code(key)
            #expect(!shortcut.isAppCommand)
            #expect(ShortcutCapture.handle(keyCode: keyCode, modifierFlags: shortcut.modifierFlags, conflict: free)
                == .record(shortcut))
        }
    }

    @MainActor
    @Test func saysWhyCommandAloneIsRefused() throws {
        let closeWindow = try #require(KeyShortcut(key: "w", modifiers: [.command]))
        #expect(ShortcutCapture.appCommand(closeWindow) == "Apps use ⌘W themselves. Add Control or Option.")
        #expect(ShortcutCapture.needsModifier == "Use Control or Option with the key.")
        #expect(ShortcutRecorder.recordingHelp == "Press keys with Control or Option. Esc cancels; Delete removes the shortcut.")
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

/// What Resolute's menus and macOS already use, which the recorder refuses.
@MainActor
@Suite struct ReservedShortcutTests {
    let menu = MainMenu.make()

    func reserved(system: [SystemShortcut] = []) -> ReservedShortcuts {
        let menu = menu
        return ReservedShortcuts(menu: { menu }, system: { system })
    }

    func shortcut(_ key: String, _ modifiers: KeyShortcut.Modifiers) throws -> KeyShortcut {
        try #require(KeyShortcut(key: key, modifiers: modifiers))
    }

    func item(_ keyEquivalent: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: "Item", action: nil, keyEquivalent: keyEquivalent)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    /// Recorded, ⌃⌥⌘Q opened the panel instead of quitting, as the first-close notice says it does.
    @Test func refusesACommandOfResolutesMenus() throws {
        let quit = try shortcut("q", [.control, .option, .command])
        let hideOthers = try shortcut("h", [.option, .command])
        let showSidebar = try shortcut("s", [.control, .command])
        let free = try shortcut("1", [.control, .option])
        #expect(reserved().use(of: quit) == "⌃⌥⌘Q is Quit Resolute in Resolute’s menus.")
        #expect(reserved().use(of: hideOthers) == "⌥⌘H is Hide Others in Resolute’s menus.")
        #expect(reserved().use(of: showSidebar) == "⌃⌘S is Show Sidebar in Resolute’s menus.")
        #expect(reserved().use(of: .openPanel) == nil)
        #expect(reserved().use(of: free) == nil)
    }

    /// The menu is read as it is built, so a command added to it is refused without a second list.
    @Test func findsEveryKeyEquivalentOfTheMenu() throws {
        func items(of menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(items(of:)) ?? []) }
        }
        let withKeys = items(of: menu).filter { !$0.keyEquivalent.isEmpty }
        #expect(withKeys.count >= 14)
        for item in withKeys {
            let shortcut = try #require(KeyShortcut(keyEquivalentOf: item), "\(item.title)")
            let found = try #require(MainMenu.item(using: shortcut, in: menu), "\(item.title)")
            #expect(KeyShortcut(keyEquivalentOf: found) == shortcut)
        }
        // ⌘Q is the hidden item's, which still works; an item hidden for good has no keys to take.
        let commandQ = try shortcut("q", [.command])
        #expect(MainMenu.item(using: commandQ, in: menu)?.title == "Close Window or Quit")
        let hidden = item("j", [.control, .command])
        let controlCommandJ = try shortcut("j", [.control, .command])
        let other = NSMenu()
        other.addItem(hidden)
        #expect(MainMenu.item(using: controlCommandJ, in: other) === hidden)
        hidden.isHidden = true
        #expect(MainMenu.item(using: controlCommandJ, in: other) == nil)
    }

    @Test func readsAKeyEquivalentAsTheKeysOfAUSKeyboard() throws {
        let commandW = try shortcut("w", [.command])
        let commandComma = try shortcut(",", [.command])
        #expect(KeyShortcut(keyEquivalentOf: item("w")) == commandW)
        #expect(KeyShortcut(keyEquivalentOf: item(",")) == commandComma)
        // Shift is in the mask, in a capital letter, or in a character Shift types.
        let shiftCommandZ = try shortcut("z", [.command, .shift])
        let shiftCommandSlash = try shortcut("/", [.command, .shift])
        #expect(KeyShortcut(keyEquivalentOf: item("z", [.command, .shift])) == shiftCommandZ)
        #expect(KeyShortcut(keyEquivalentOf: item("Z")) == shiftCommandZ)
        #expect(KeyShortcut(keyEquivalentOf: item("?")) == shiftCommandSlash)
        // Keys that type no character have one of AppKit's.
        let commandDelete = try shortcut("delete", [.command])
        let optionReturn = try shortcut("return", [.option])
        let controlUp = try shortcut("up", [.control])
        let plainF5 = try shortcut("f5", [])
        let upArrow = try #require(Unicode.Scalar(NSUpArrowFunctionKey))
        let f5 = try #require(Unicode.Scalar(NSF5FunctionKey))
        #expect(KeyShortcut(keyEquivalentOf: item("\u{8}")) == commandDelete)
        #expect(KeyShortcut(keyEquivalentOf: item("\r", [.option])) == optionReturn)
        #expect(KeyShortcut(keyEquivalentOf: item(String(Character(upArrow)), [.control])) == controlUp)
        #expect(KeyShortcut(keyEquivalentOf: item(String(Character(f5)), [])) == plainF5)
        // No key equivalent, or a key no shortcut can have.
        #expect(KeyShortcut(keyEquivalentOf: item("")) == nil)
        #expect(KeyShortcut(keyEquivalentOf: item("é")) == nil)
        // macOS adds window tiling to the Window menu with the Globe key, which is not ⌃F.
        // Only its own items can have the Globe key, so the mask is given as it reads there.
        let controlF = try shortcut("f", [.control])
        #expect(KeyShortcut(keyEquivalent: "f", modifierMask: [.control]) == controlF)
        #expect(KeyShortcut(keyEquivalent: "f", modifierMask: [.control, .function]) == nil)
    }

    @Test func refusesAShortcutOfMacOS() throws {
        let up = try #require(KeyShortcut.keyCodes["up"])
        let controlUp = try shortcut("up", [.control])
        let controlOptionUp = try shortcut("up", [.control, .option])
        let controlDown = try shortcut("down", [.control])
        let taken = reserved(system: [SystemShortcut(keyCode: up, modifiers: [.control])])
        #expect(taken.use(of: controlUp) == "macOS already uses ⌃↑ for a shortcut of its own.")
        #expect(taken.use(of: controlOptionUp) == nil)
        #expect(taken.use(of: controlDown) == nil)
        // A menu's command is named first.
        let showSidebar = try shortcut("s", [.control, .command])
        let both = reserved(system: [SystemShortcut(showSidebar)])
        #expect(both.use(of: showSidebar) == "⌃⌘S is Show Sidebar in Resolute’s menus.")
    }

    /// Carbon's list, as `CopySymbolicHotKeys` gives it: ⌃↑ carries the bit that marks arrow
    /// and function keys, and a shortcut that is turned off takes nothing.
    @Test func readsTheShortcutsMacOSHasTurnedOn() {
        func entry(code: Int, modifiers: Int, enabled: Bool) -> [String: Any] {
            ["kHISymbolicHotKeyCode": code, "kHISymbolicHotKeyModifiers": modifiers, "kHISymbolicHotKeyEnabled": enabled]
        }
        #expect(SystemShortcut(symbolicHotKey: entry(code: 126, modifiers: 135_168, enabled: true))
            == SystemShortcut(keyCode: 126, modifiers: [.control]))
        #expect(SystemShortcut(symbolicHotKey: entry(code: 49, modifiers: 256, enabled: true))
            == SystemShortcut(keyCode: 49, modifiers: [.command]))
        #expect(SystemShortcut(symbolicHotKey: entry(code: 53, modifiers: 2304, enabled: true))
            == SystemShortcut(keyCode: 53, modifiers: [.option, .command]))
        #expect(SystemShortcut(symbolicHotKey: entry(code: 20, modifiers: 768, enabled: false)) == nil)
        #expect(SystemShortcut(symbolicHotKey: ["kHISymbolicHotKeyCode": 20]) == nil)
        #expect(SystemShortcut(symbolicHotKey: entry(code: 70_000, modifiers: 256, enabled: true)) == nil)
        // The Mac's own list reads without a permission; what is in it is the person's choice.
        _ = SystemShortcut.enabled()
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
    /// the view that takes its keys. Resolute's menus are reserved; this Mac's own shortcuts
    /// are left out, so the tests read the same on every Mac.
    func recordingWindow() async throws -> (window: NSWindow, catcher: KeyCatcherView) {
        let outcome = outcome
        let window = offscreenWindow()
        let menu = MainMenu.make()
        window.contentViewController = NSHostingController(rootView: ShortcutRecorder(
            shortcut: Binding(get: { outcome.shortcut }, set: { outcome.shortcut = $0 }),
            startsRecording: true,
            reserved: ReservedShortcuts(menu: { menu }, system: { [] }),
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

    /// The recorder takes ⌘W and ⌃⌥⌘Q like every key while it records. Neither becomes the
    /// shortcut, and it keeps recording for a key that can.
    @Test func keysThatBelongElsewhereAreTakenButNotRecorded() async throws {
        let (window, catcher) = try await recordingWindow()
        defer { window.close() }
        let commandW = try keyDown("w", [.command])
        let quitResolute = try keyDown("q", [.control, .option, .command])
        let controlOptionQ = try keyDown("q", [.control, .option])
        #expect(catcher.performKeyEquivalent(with: commandW))
        #expect(catcher.performKeyEquivalent(with: quitResolute))
        #expect(outcome.shortcut == .openPanel)
        #expect(outcome.finishes == 0)
        #expect(catcher.isActive)
        #expect(catcher.performKeyEquivalent(with: controlOptionQ))
        #expect(outcome.shortcut == KeyShortcut(key: "q", modifiers: [.control, .option]))
        #expect(outcome.finishes == 1)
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
