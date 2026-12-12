import AppKit
import ResoluteDesign
import ResoluteKit
import SwiftUI

/// Records a shortcut that works from anywhere: the panel's in Settings, a preset's on the
/// Presets page. Nil means no shortcut.
///
/// At rest it shows the shortcut as Figma writes it (Settings › General draws "⌃⌥R" as a
/// form row's value). Clicking it records: the next key pressed with Control or Option
/// becomes the shortcut, Esc cancels and Delete clears. A shortcut that something already
/// has is refused with a line that says what: the panel or another preset, a command in
/// Resolute's menus, a shortcut of macOS, or, for Command alone, the app in front. While it
/// records, the shortcuts that work from anywhere are paused, so pressing one records it
/// instead of running it. Recording also ends, without a new shortcut, when its window
/// closes or another window or app takes the keyboard, so the shortcuts are never left
/// paused.
struct ShortcutRecorder: View {
    @Binding var shortcut: KeyShortcut?
    /// How the shortcut is drawn at rest.
    var style: ShortcutLabel.Style
    /// What already uses a shortcut, said in a sentence; nil when it is free.
    var conflict: (KeyShortcut) -> String?
    /// What Resolute's menus and macOS use; nil for the app's and this Mac's.
    var reserved: ReservedShortcuts?
    /// Called when recording ends, with a new shortcut or without.
    var onFinish: (() -> Void)?

    @State private var isRecording: Bool
    @State private var heldModifiers: NSEvent.ModifierFlags = []
    @State private var message: String?

    init(
        shortcut: Binding<KeyShortcut?>,
        style: ShortcutLabel.Style = .formRow,
        startsRecording: Bool = false,
        conflict: @escaping (KeyShortcut) -> String? = { _ in nil },
        reserved: ReservedShortcuts? = nil,
        onFinish: (() -> Void)? = nil
    ) {
        self.init(
            shortcut: shortcut, style: style, startsRecording: startsRecording, message: nil,
            conflict: conflict, reserved: reserved, onFinish: onFinish
        )
    }

    /// For the gallery: a recorder already recording, with the line it shows after a refusal.
    init(
        shortcut: Binding<KeyShortcut?>,
        style: ShortcutLabel.Style,
        startsRecording: Bool,
        message: String?,
        conflict: @escaping (KeyShortcut) -> String? = { _ in nil },
        reserved: ReservedShortcuts? = nil,
        onFinish: (() -> Void)? = nil
    ) {
        _shortcut = shortcut
        self.style = style
        self.conflict = conflict
        self.reserved = reserved
        self.onFinish = onFinish
        _isRecording = State(initialValue: startsRecording)
        _message = State(initialValue: message)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: Metrics.Spacing.xSmall) {
            Button(action: toggleRecording) {
                label
            }
            .buttonStyle(.plain)
            .background {
                KeyCatcher(
                    isActive: isRecording,
                    onKey: handle,
                    onModifiers: { heldModifiers = $0.intersection(ShortcutCapture.shortcutModifiers) },
                    onResign: { finish() }
                )
            }
            .help(isRecording ? Self.recordingHelp : Self.restingHelp)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(isRecording ? Self.recordingHelp : Self.restingHelp)
            .accessibilityAction(named: "Clear Shortcut") {
                shortcut = nil
                finish()
            }
            if isRecording, let message {
                Text(message)
                    .textStyle(.footnote)
                    .foregroundStyle(Palette.warningText)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    @ViewBuilder private var label: some View {
        if isRecording {
            Text(heldModifiers.isEmpty ? Self.prompt : ShortcutLabel.text(key: "", modifiers: heldModifiers))
                .textStyle(style == .chip ? .footnoteEmphasized : .body)
                .foregroundStyle(Palette.accent)
                .lineLimit(1)
                .padding(.horizontal, Metrics.ShortcutChip.horizontalPadding)
                .padding(.vertical, Metrics.ShortcutChip.verticalPadding)
                .background(
                    RoundedRectangle(cornerRadius: Metrics.ShortcutChip.cornerRadius, style: .continuous)
                        .fill(Palette.surfaceAccentTint)
                )
        } else if let shortcut {
            ShortcutLabel(shortcut.displayText, style: style)
                .contentShape(Rectangle())
        } else {
            Text(Self.none)
                .textStyle(style == .chip ? .footnoteEmphasized : .body)
                .foregroundStyle(Palette.labelTertiary)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
    }

    /// "Shortcut, Control-Option-R", "Shortcut, none", "Recording shortcut".
    private var accessibilityLabel: String {
        if isRecording { return "Recording shortcut" }
        return "Shortcut, " + (shortcut?.spokenText ?? "none")
    }

    private func toggleRecording() {
        if isRecording {
            finish()
        } else {
            message = nil
            heldModifiers = []
            isRecording = true
        }
    }

    private func handle(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        let reserved = reserved ?? .live
        // Resolute's own shortcuts first: theirs is the sentence that says where to change one.
        let taken: (KeyShortcut) -> String? = { conflict($0) ?? reserved.use(of: $0) }
        switch ShortcutCapture.handle(keyCode: keyCode, modifierFlags: modifierFlags, conflict: taken) {
        case .record(let recorded):
            shortcut = recorded
            finish()
        case .cancel:
            finish()
        case .clear:
            shortcut = nil
            finish()
        case .refuse(let reason):
            message = reason
        }
    }

    private func finish() {
        guard isRecording else { return }
        isRecording = false
        message = nil
        heldModifiers = []
        onFinish?()
    }

    static let prompt = "Type Shortcut"
    static let none = "None"
    static let restingHelp = "Click to record a new shortcut."
    static let recordingHelp = "Press keys with Control or Option. Esc cancels; Delete removes the shortcut."
}

/// Tells the shortcuts that work from anywhere to pause while a recorder records, so a key
/// pressed into the recorder isn't taken by one of them.
enum ShortcutRecording {
    static let didBegin = Notification.Name("ResoluteShortcutRecordingDidBegin")
    static let didEnd = Notification.Name("ResoluteShortcutRecordingDidEnd")

    static func post(_ name: Notification.Name, center: NotificationCenter = .default) {
        center.post(name: name, object: nil)
    }

    /// One recorder's hold on the shortcuts that work from anywhere: they are paused from the
    /// moment it is made until it is let go. Whoever records keeps it, so a recorder that
    /// goes away while it records lets go too, and the shortcuts can't stay paused.
    final class Hold {
        private let center: NotificationCenter

        init(center: NotificationCenter = .default) {
            self.center = center
            ShortcutRecording.post(ShortcutRecording.didBegin, center: center)
        }

        deinit {
            ShortcutRecording.post(ShortcutRecording.didEnd, center: center)
        }
    }
}

/// The view that takes the keyboard while the recorder records: every key goes to it,
/// key equivalents such as ⌘Q included, so a shortcut can use ⌘.
private struct KeyCatcher: NSViewRepresentable {
    var isActive: Bool
    var onKey: (UInt16, NSEvent.ModifierFlags) -> Void
    var onModifiers: (NSEvent.ModifierFlags) -> Void
    var onResign: () -> Void

    func makeNSView(context: Context) -> KeyCatcherView {
        KeyCatcherView()
    }

    func updateNSView(_ view: KeyCatcherView, context: Context) {
        view.onKey = onKey
        view.onModifiers = onModifiers
        view.onResign = onResign
        guard view.isActive != isActive else { return }
        view.isActive = isActive
        if isActive {
            // The view may not be in its window yet, and SwiftUI may be moving focus to the
            // button that was clicked; take the keyboard after both.
            Task { @MainActor [weak view] in
                guard let view, view.isActive, let window = view.window else { return }
                // A popover's window takes the keyboard only once it is key.
                if NSApp.isActive, window.canBecomeKey, !window.isKeyWindow { window.makeKey() }
                window.makeFirstResponder(view)
            }
        } else if view.window?.firstResponder === view {
            view.window?.makeFirstResponder(nil)
        }
    }

    /// SwiftUI took the recorder away, as when its popover closes.
    static func dismantleNSView(_ view: KeyCatcherView, coordinator: ()) {
        view.isActive = false
    }
}

final class KeyCatcherView: NSView {
    /// Whether the recorder records. While it does, the shortcuts that work from anywhere
    /// are paused.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            hold = isActive ? ShortcutRecording.Hold(center: recordingCenter) : nil
        }
    }
    var onKey: ((UInt16, NSEvent.ModifierFlags) -> Void)?
    var onModifiers: ((NSEvent.ModifierFlags) -> Void)?
    /// Told when recording ends because the view, or its window, lost the keyboard.
    var onResign: (() -> Void)?

    private let recordingCenter: NotificationCenter
    private var hold: ShortcutRecording.Hold?
    private var windowTokens: [NotificationToken] = []

    /// `recordingCenter` is told while the view records; tests use their own.
    init(recordingCenter: NotificationCenter = .default) {
        self.recordingCenter = recordingCenter
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var acceptsFirstResponder: Bool { isActive }

    /// A window that closes keeps its views and their first responder, and so does one that
    /// another window or app takes the keyboard from, so the window says when recording ends.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowTokens = []
        guard let window else { return }
        windowTokens = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification].map { name in
            NotificationToken(center: .default, name: name, object: window) { [weak self] in
                self?.stopRecording()
            }
        }
    }

    /// Ends recording because the window closed or lost the keyboard, as Esc does.
    private func stopRecording() {
        guard isActive else { return }
        isActive = false
        onResign?()
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    override func keyDown(with event: NSEvent) {
        guard isActive else { return super.keyDown(with: event) }
        if !event.isARepeat { onKey?(event.keyCode, event.modifierFlags) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isActive, window?.firstResponder === self, event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat { onKey?(event.keyCode, event.modifierFlags) }
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        if isActive { onModifiers?(event.modifierFlags) }
        super.flagsChanged(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, isActive {
            // Clicking elsewhere ends recording, as Esc does.
            isActive = false
            onResign?()
        }
        return resigned
    }
}
