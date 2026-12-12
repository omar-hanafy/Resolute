import Foundation

/// Errors Resolute reports to people.
public enum ResoluteError: Error, Equatable, Sendable {
    case noDisplays
    case displayNotFound(String)
    case ambiguousDisplay(String, matches: [String])
    case modeNotFound(String, suggestions: [String])
    case refreshRateNotOffered(resolution: String, rate: String, offered: [String])
    case hiddenModeNeedsConfirmation(String)
    case currentModeUnknown(display: String)
    case revertFailed(display: String)
    case modeNotApplied(display: String)
    case coreGraphics(code: Int32, operation: String)
    case mirroringNeedsTwoDisplays
    case invalidResolution(String)
    case sizeTooLarge(String)
    case invalidFlags(String)
    case invalidEntry(String)
    case overrideUnreadable(path: String, reason: String)
    case commandFailed(status: Int32, message: String)
    case cancelled
    case needsRoot
    case lockUnavailable(path: String, reason: String)
    case overridesBusy
    /// A command-line mistake found after parsing.
    case usage(String)
    /// The override file is not what it was when the change was based on it.
    case overrideChanged(path: String)
    /// The person kept a mode on trial, but the display went away before it was saved.
    case displayWentAway(display: String)
    /// A display went away during a trial and did not come back in time to be reverted.
    case displayDidNotReturn(display: String)
    /// The display showed another mode than the one on trial when the person answered.
    case displayChangedDuringTrial(display: String)
    /// The app has a Keep/Revert question up or on its way, so a hidden mode can't be tried
    /// now; why, in the app's words.
    case appBusy(String)
}

extension ResoluteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noDisplays:
            "No online displays were found."
        case .displayNotFound(let selector):
            "No display matches “\(selector)”. Run `resolute displays` to list them."
        case .ambiguousDisplay(let selector, let matches):
            "“\(selector)” matches more than one display: \(matches.joined(separator: ", "))."
        case .modeNotFound(let query, let suggestions):
            suggestions.isEmpty
                ? "No display mode matches \(query)."
                : "No display mode matches \(query). Closest: \(suggestions.joined(separator: ", "))."
        case .refreshRateNotOffered(let resolution, let rate, let offered):
            "\(resolution) has no \(rate) mode. It offers \(ListFormat.and(offered))."
        case .hiddenModeNeedsConfirmation(let query):
            "\(query) is a hidden mode that macOS does not list. Pass --allow-hidden to use it."
        case .revertFailed(let display):
            "The previous mode of \(display) could not be restored. Logging out brings back the mode macOS saved for it."
        case .modeNotApplied(let display):
            "\(display) did not switch to that mode, so it was left as it was. The display may not support the mode."
        case .currentModeUnknown(let display):
            "The current mode of \(display) is unknown, so there is no resolution to keep. Give one, for example 1920x1080."
        case .coreGraphics(let code, let operation):
            "CoreGraphics could not \(operation): \(CGErrorName.name(for: code)) (\(code))."
        case .mirroringNeedsTwoDisplays:
            "Mirroring needs at least two displays."
        case .invalidResolution(let text):
            "“\(text)” is not a resolution. Use WIDTHxHEIGHT, optionally followed by one @2x or @1x and one refresh rate, for example 1920x1080@2x@60."
        case .sizeTooLarge(let text):
            "“\(text)” is larger than any display: sizes go up to \(ModeQuery.maximumDimension)."
        case .invalidFlags(let text):
            "“\(text)” is not a flags value. Use two 32-bit hex words, for example 00000009,00a00000."
        case .invalidEntry(let message):
            message
        case .overrideUnreadable(let path, let reason):
            "Could not read \(path): \(reason)"
        case .commandFailed(let status, let message):
            message.isEmpty ? "The command failed with status \(status)." : message
        case .cancelled:
            "The operation was cancelled."
        case .usage(let message):
            message
        case .lockUnavailable(let path, let reason):
            "Could not use the lock file \(path): \(reason). Remove it and try again."
        case .overridesBusy:
            "Another Resolute command has been editing overrides for too long. Try again when it has finished."
        case .needsRoot:
            "Writing display overrides needs administrator rights. Run the command with sudo, or use the Resolute app."
        case .overrideChanged(let path):
            "\(path) changed after Resolute read it, so it was left as it is. Look at the new version, then make the change again."
        case .displayWentAway(let display):
            "\(display) went away before the new mode could be saved, so it was not saved. If the display comes back in that mode, it lasts until you log out."
        case .displayDidNotReturn(let display):
            "\(display) did not come back in time, so its previous mode was not restored. Logging out brings back the mode macOS saved for it."
        case .displayChangedDuringTrial(let display):
            "\(display) was showing another mode when you answered, so the mode on trial was not kept."
        case .appBusy(let reason):
            "\(reason) No display settings changed."
        }
    }
}

/// Names for CoreGraphics error codes (`CGError`).
public enum CGErrorName {
    public static func name(for code: Int32) -> String {
        switch code {
        case 0: "success"
        case 1000: "failure"
        case 1001: "illegal argument"
        case 1002: "invalid connection"
        case 1003: "invalid context"
        case 1004: "cannot complete"
        case 1006: "not implemented"
        case 1007: "range check"
        case 1008: "type check"
        case 1010: "invalid operation"
        case 1011: "none available"
        default: "error"
        }
    }
}

/// Joining words for messages.
enum ListFormat {
    /// "a", "a and b", "a, b and c"
    static func and(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }
}
