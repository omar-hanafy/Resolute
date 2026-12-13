import Foundation
import ResoluteKit

/// Text and JSON formatting shared by the commands.
enum Output {
    static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// "1728 × 1117 HiDPI (3456 × 2234 px) @ 120 Hz, mode 54"
    static func describe(_ mode: DisplayMode) -> String {
        var text = mode.sizeText
        if mode.isHiDPI { text += " HiDPI (\(mode.pixelSizeText) px)" }
        let rate = RefreshRate.format(mode.refreshRate)
        if !rate.isEmpty { text += " @ \(rate)" }
        text += ", mode \(mode.modeID)"
        if mode.origin == .hidden { text += ", hidden" }
        return text
    }

    /// Left-aligned columns separated by two spaces.
    static func table(_ rows: [[String]], indent: String = "") -> String {
        var widths: [Int] = []
        for row in rows {
            for (column, cell) in row.enumerated() {
                if column < widths.count {
                    widths[column] = max(widths[column], cell.count)
                } else {
                    widths.append(cell.count)
                }
            }
        }
        return rows.map { row in
            var line = indent
            for (column, cell) in row.enumerated() {
                line += cell
                if column < row.count - 1 {
                    line += String(repeating: " ", count: widths[column] - cell.count + 2)
                }
            }
            while line.hasSuffix(" ") { line.removeLast() }
            return line
        }.joined(separator: "\n")
    }

    /// A folder's path without the trailing slash, to end a sentence with.
    static func folder(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// "2026-09-25 14:03:12", in this Mac's time zone.
    static func localTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    static func hex(_ value: UInt32) -> String {
        String(value, radix: 16)
    }

    /// True for text that starts like WIDTHxHEIGHT: a number, then an x. A stray word, even
    /// one with an x in it such as "Pro Display XDR", is not.
    static func looksLikeSize(_ text: String) -> Bool {
        let compact = text.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: " ", with: "")
        guard let separator = compact.firstIndex(of: "x") else { return false }
        let width = compact[..<separator]
        return !width.isEmpty && width.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// `text`, quoted for a shell when it needs to be.
    static func shellWord(_ text: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:/@"))
        return text.unicodeScalars.allSatisfy(plain.contains) && !text.isEmpty ? text : Shell.quote(text)
    }

    /// Whether hidden modes can be used on `display`, for JSON output.
    static func hiddenModes(_ display: Display) -> String {
        switch display.privateModes {
        case .trusted: "available"
        case .unavailable: "unavailable"
        case .untrusted(let reason): "ignored: \(reason)"
        }
    }

    /// Writes `text` to `descriptor` and gives up quietly when it cannot be written. A closed
    /// terminal fails every write, and `FileHandle.write(_:)` raises for that, which ends the
    /// process: a command that still has a trial to undo must outlive its terminal.
    static func write(_ text: String, to descriptor: Int32) {
        var bytes = Array(text.utf8)[...]
        // The prompt's descriptor may be nonblocking; a full terminal gets a moment, not forever.
        var waits = 0
        while !bytes.isEmpty {
            let written = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                bytes = bytes.dropFirst(written)
            } else if written < 0, errno == EINTR {
                continue
            } else if written < 0, errno == EAGAIN || errno == EWOULDBLOCK, waits < 10 {
                waits += 1
                var ready = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                _ = poll(&ready, 1, 100)
            } else {
                return
            }
        }
    }
}
