import AppKit
import ResoluteKit

/// Shortcuts that work from anywhere: the panel's (Settings › General) and each preset's.
/// They are the presets file's `KeyShortcut`, with what registering one needs: the key's
/// virtual key code and AppKit's modifier flags. Keys are named by their place on a US
/// keyboard ("r", "f1", "left"), so a shortcut means the same key on every layout.
extension KeyShortcut {
    /// The panel's shortcut until the person changes it (Figma: Settings › General, Open the panel).
    static let openPanel = KeyShortcut(key: "r", modifiers: [.control, .option])!

    /// A shortcut that can work from anywhere: a key Resolute can register and at least one
    /// modifier besides Shift, so it never takes a key away from typing.
    var isGlobal: Bool {
        Self.keyCodes[key] != nil && !modifiers.subtracting(.shift).isEmpty
    }

    /// A key with Command, or Command and Shift, and nothing else: what apps use for their
    /// own commands (⌘C, ⌘W, ⇧⌘Z). A shortcut that works from anywhere is taken before the
    /// app in front sees the key, so one of these would take that command from every app.
    /// Function keys are left out: apps seldom use them with Command, and what macOS does
    /// with them is refused as a shortcut of its own.
    var isAppCommand: Bool {
        modifiers.subtracting(.shift) == .command && !Self.functionKeys.contains(key)
    }

    /// Reads a spec such as "control+option+r", as the preferences keep it. Only a shortcut
    /// that can work from anywhere is read.
    init?(spec: String) {
        var parts = spec.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.popLast() else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            guard let modifier = Self.modifierNames[part.lowercased()], !modifiers.contains(modifier) else { return nil }
            modifiers.insert(modifier)
        }
        guard let shortcut = KeyShortcut(key: key, modifiers: modifiers), shortcut.isGlobal else { return nil }
        self = shortcut
    }

    /// The shortcut of a key pressed in a shortcut recorder; nil for a key that can't work
    /// from anywhere.
    init?(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        guard let key = Self.keyCodes.first(where: { $0.value == keyCode })?.key else { return nil }
        guard let shortcut = KeyShortcut(key: key, modifiers: Modifiers(modifierFlags)), shortcut.isGlobal else { return nil }
        self = shortcut
    }

    /// The shortcut that is a menu item's key equivalent; nil for an item without one.
    @MainActor
    init?(keyEquivalentOf item: NSMenuItem) {
        self.init(keyEquivalent: item.keyEquivalent, modifierMask: item.keyEquivalentModifierMask)
    }

    /// The shortcut a menu's key equivalent stands for, with its key named by its place on a
    /// US keyboard as every shortcut's is: "?" is Shift with "/". Nil without a key
    /// equivalent, or with one no shortcut can have, such as the Globe key ones macOS adds to
    /// the Window menu.
    init?(keyEquivalent: String, modifierMask: NSEvent.ModifierFlags) {
        guard keyEquivalent.count == 1, let character = keyEquivalent.first, !modifierMask.contains(.function) else {
            return nil
        }
        var modifiers = Modifiers(modifierMask)
        let key: String
        if let named = Self.keyEquivalentKeys[character] {
            key = named
        } else if let unshifted = Self.shiftedKeys[character] {
            key = unshifted
            modifiers.insert(.shift)
        } else if character.isUppercase {
            // AppKit reads a capital letter as the letter with Shift.
            key = character.lowercased()
            modifiers.insert(.shift)
        } else {
            key = String(character)
        }
        guard Self.keyCodes[key] != nil, let shortcut = KeyShortcut(key: key, modifiers: modifiers) else { return nil }
        self = shortcut
    }

    /// "control+option+r": how the preferences store it.
    var spec: String {
        (modifiers.names + [key]).joined(separator: "+")
    }

    /// The macOS virtual key code (`kVK_…`), which shortcut registration takes.
    var keyCode: UInt16 { Self.keyCodes[key] ?? 0 }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }

    private static let modifierNames: [String: Modifiers] = [
        "control": .control, "option": .option, "shift": .shift, "command": .command,
    ]

    /// F1 to F20.
    private static let functionKeys = Set((1...20).map { "f\($0)" })

    /// What a US keyboard types with Shift, and the key it is on.
    private static let shiftedKeys: [Character: String] = [
        "~": "`", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9",
        ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".",
        "?": "/",
    ]

    /// The characters AppKit uses in key equivalents for keys that type none, and their keys.
    private static let keyEquivalentKeys: [Character: String] = {
        var keys: [Character: String] = [
            "\r": "return", "\t": "tab", " ": "space", "\u{8}": "delete", "\u{7F}": "forwarddelete",
            "\u{1B}": "escape",
        ]
        let special: [(Int, String)] = [
            (NSUpArrowFunctionKey, "up"), (NSDownArrowFunctionKey, "down"), (NSLeftArrowFunctionKey, "left"),
            (NSRightArrowFunctionKey, "right"), (NSHomeFunctionKey, "home"), (NSEndFunctionKey, "end"),
            (NSPageUpFunctionKey, "pageup"), (NSPageDownFunctionKey, "pagedown"), (NSDeleteFunctionKey, "forwarddelete"),
        ]
        for (code, name) in special + (1...20).map({ (NSF1FunctionKey + $0 - 1, "f\($0)") }) {
            if let scalar = Unicode.Scalar(code) { keys[Character(scalar)] = name }
        }
        return keys
    }()

    /// Keys by their US-keyboard names, with the virtual key codes of HIToolbox's Events.h.
    static let keyCodes: [String: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
        "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
        "[": 0x21, "i": 0x22, "p": 0x23, "return": 0x24, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28,
        ";": 0x29, "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "tab": 0x30,
        "space": 0x31, "`": 0x32, "delete": 0x33, "escape": 0x35,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F, "f13": 0x69, "f14": 0x6B, "f15": 0x71,
        "f16": 0x6A, "f17": 0x40, "f18": 0x4F, "f19": 0x50, "f20": 0x5A,
        "home": 0x73, "pageup": 0x74, "forwarddelete": 0x75, "end": 0x77, "pagedown": 0x79,
        "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
    ]
}

extension KeyShortcut.Modifiers {
    /// The shortcut modifiers among AppKit's flags; Caps Lock, Fn and the like don't count.
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}
