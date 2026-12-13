import AppKit
import Carbon.HIToolbox
import ResoluteKit

/// Key combinations that already mean something besides Resolute's own shortcuts: a command
/// in Resolute's menus, or a shortcut of macOS itself. A shortcut that works from anywhere is
/// taken before a menu sees the key, so recording ⌃⌥⌘Q would stop Quit Resolute from
/// quitting, and macOS acts on its own shortcuts first, so such a shortcut would never
/// arrive. The recorder refuses both and says what has the keys.
@MainActor
struct ReservedShortcuts {
    /// Resolute's menu bar.
    var menu: @MainActor () -> NSMenu?
    /// The shortcuts macOS has turned on.
    var system: @MainActor () -> [SystemShortcut]

    /// The app's menu bar and the shortcuts macOS has turned on now.
    static let live = ReservedShortcuts(menu: { NSApp.mainMenu }, system: { SystemShortcut.enabled() })

    /// What already uses `shortcut`, in a sentence; nil when neither a menu nor macOS does.
    func use(of shortcut: KeyShortcut) -> String? {
        if let item = menu().flatMap({ MainMenu.item(using: shortcut, in: $0) }) {
            return "\(shortcut.displayText) is \(item.title) in Resolute’s menus."
        }
        if system().contains(SystemShortcut(shortcut)) {
            return "macOS already uses \(shortcut.displayText) for a shortcut of its own."
        }
        return nil
    }
}

/// A shortcut of macOS itself, as System Settings › Keyboard › Keyboard Shortcuts lists them:
/// ⌃↑ for Mission Control, ⌃Space for the input source, ⌥⌘D for the Dock.
struct SystemShortcut: Equatable, Sendable {
    /// The key's virtual key code (`kVK_…`).
    var keyCode: UInt16
    var modifiers: KeyShortcut.Modifiers

    init(keyCode: UInt16, modifiers: KeyShortcut.Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// `shortcut` as macOS would list it.
    init(_ shortcut: KeyShortcut) {
        self.init(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
    }

    /// Reads one entry of Carbon's list; nil for a shortcut that is turned off.
    init?(symbolicHotKey entry: [String: Any]) {
        guard (entry[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue == true,
              let code = (entry[kHISymbolicHotKeyCode as String] as? NSNumber)?.intValue,
              let keyCode = UInt16(exactly: code),
              let carbon = (entry[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.intValue
        else { return nil }
        // Carbon's mask also marks function and arrow keys, which the key code already says.
        var modifiers: KeyShortcut.Modifiers = []
        if carbon & controlKey != 0 { modifiers.insert(.control) }
        if carbon & optionKey != 0 { modifiers.insert(.option) }
        if carbon & shiftKey != 0 { modifiers.insert(.shift) }
        if carbon & cmdKey != 0 { modifiers.insert(.command) }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// The shortcuts macOS has turned on, from `CopySymbolicHotKeys`, which needs no
    /// permission. Empty when macOS doesn't say.
    static func enabled() -> [SystemShortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        return entries.compactMap(SystemShortcut.init(symbolicHotKey:))
    }
}
