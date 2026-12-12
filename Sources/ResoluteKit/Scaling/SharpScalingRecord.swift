import CryptoKit
import Foundation

/// What Sharp Scaling saved for a display, kept in the display's override file under `key`.
///
/// It lives in the override file rather than in Resolute's support folder because it
/// describes that file. The same privileged, backed-up install writes it with the sizes, so
/// the two never disagree. It is system-wide like the override, so the app and `resolute`,
/// with sudo or without, read the same one. And it goes away with the file when an earlier
/// backup is restored or the override is removed, so it never claims sizes that are gone.
/// Resolute's override editors keep keys they don't know, and macOS ignores them.
public struct SharpScalingRecord: Hashable, Sendable {
    /// The override key the record is kept under.
    public static let key = "ResoluteSharpScaling"
    /// The record's format. A newer one is refused rather than misread.
    public static let version = 1

    /// The override before Sharp Scaling first changed it, so turning it off can put it back.
    public struct Original: Hashable, Sendable {
        /// Where it came from: a file of its own, the file macOS ships, or nowhere.
        public var source: OverrideStore.Source
        /// The SHA-256 of the installed file Sharp Scaling replaced, which finds that file's
        /// backup; nil when it replaced none.
        public var backupDigest: String?
        /// The SHA-256 of its contents (see `fingerprint(of:)`), so turning Sharp Scaling
        /// off can tell whether anything else changed the file since.
        public var fingerprint: String

        public init(source: OverrideStore.Source, backupDigest: String?, fingerprint: String) {
            self.source = source
            self.backupDigest = backupDigest
            self.fingerprint = fingerprint
        }
    }

    /// The display a switch was asked for, the mode it used then, and who asked. Identical
    /// displays share one override file, a display may be changed again before the sizes are
    /// ready, and the file is there for every user of the Mac, each with display settings of
    /// their own. So the switch goes only to this display, only while it still uses this
    /// mode, and only for this user.
    public struct SwitchOrigin: Hashable, Sendable {
        /// The mode's size in points.
        public var size: SharpSize
        /// The mode's size in pixels, which tells a 1× mode from a sharp one of the same size.
        public var pixels: SharpSize
        /// The display's serial number; 0 when it reports none, as identical displays may.
        public var serialNumber: UInt32
        /// The user who asked, by ID.
        public var user: UInt32

        public init(size: SharpSize, pixels: SharpSize, serialNumber: UInt32, user: UInt32) {
            self.size = size
            self.pixels = pixels
            self.serialNumber = serialNumber
            self.user = user
        }

        /// `display` and the mode it uses now, asked for by `user`; nil when macOS doesn't
        /// say which mode that is.
        public init?(_ display: Display, user: UInt32 = SwitchOrigin.currentUser()) {
            guard let mode = display.currentMode else { return nil }
            self.init(
                size: SharpSize(mode), pixels: SharpSize(width: mode.pixelWidth, height: mode.pixelHeight),
                serialNumber: display.serialNumber, user: user
            )
        }

        /// The user at this Mac now: the one who ran `sudo`, when this runs as root for them.
        public static func currentUser(
            environment: [String: String] = ProcessInfo.processInfo.environment, effective: UInt32 = geteuid()
        ) -> UInt32 {
            guard effective == 0, let asker = environment["SUDO_UID"].flatMap(UInt32.init) else { return effective }
            return asker
        }

        /// Whether `display` can be the one the switch was asked for. Displays that report
        /// the same serial number, or none, can't be told apart.
        public func names(_ display: Display) -> Bool {
            display.serialNumber == serialNumber
        }

        /// Whether `mode` is the mode the display used: the same size in points and pixels,
        /// at any refresh rate.
        public func isShown(by mode: DisplayMode) -> Bool {
            SharpSize(mode) == size && mode.pixelWidth == pixels.width && mode.pixelHeight == pixels.height
        }
    }

    /// When the sizes were last written.
    public var saved: Date
    /// The sharp sizes, Larger Text first.
    public var sizes: [SharpSize]
    /// The sizes Sharp Scaling wrote. The others were in the file already, and stay in it
    /// when Sharp Scaling is turned off.
    public var added: [SharpSize]
    /// The 1× entries Sharp Scaling wrote with its sizes.
    public var partners: [ScaleResolution]
    /// The sizes macOS offered when they were written. One it offers now that it didn't
    /// then shows that the display has read the file since.
    public var offered: [SharpSize]
    /// The size to switch to once macOS offers it, when that was asked for.
    public var switchTo: SharpSize?
    /// The display that switch was asked for, the mode it used then, and who asked. Nil with
    /// no switch, and in a record that doesn't say: its switch is then left to the person,
    /// since nothing tells which display it was for or whether that display was changed since.
    public var switchFrom: SwitchOrigin?
    public var original: Original

    public init(
        saved: Date,
        sizes: [SharpSize],
        added: [SharpSize],
        partners: [ScaleResolution],
        offered: [SharpSize],
        switchTo: SharpSize?,
        switchFrom: SwitchOrigin? = nil,
        original: Original
    ) {
        self.saved = saved
        self.sizes = sizes
        self.added = added
        self.partners = partners
        self.offered = offered
        self.switchTo = switchTo
        self.switchFrom = switchFrom
        self.original = original
    }

    /// The record in `override`; nil when it has none. One that can't be read throws, rather
    /// than passing for Sharp Scaling being off and losing what it saved.
    public init?(in override: DisplayOverride) throws {
        guard let value = override.otherKeys.dictionary[Self.key] else { return nil }
        let damaged = ResoluteError.overrideUnreadable(
            path: override.key.relativePath,
            reason: "its Sharp Scaling record is damaged. resolute overrides backups lists earlier versions of the file to restore"
        )
        guard let list = value as? [String: Any], let version = list["version"] as? Int, version >= 1 else { throw damaged }
        guard version <= Self.version else {
            throw ResoluteError.overrideUnreadable(
                path: override.key.relativePath, reason: "its Sharp Scaling record comes from a newer version of Resolute"
            )
        }
        func sizes(_ name: String) throws -> [SharpSize] {
            guard let texts = list[name] as? [String] else { throw damaged }
            return try texts.map { text in
                guard let size = SharpSize(text) else { throw damaged }
                return size
            }
        }
        guard let saved = list["saved"] as? Date,
              let original = list["original"] as? [String: Any],
              let source = (original["source"] as? String).flatMap(Self.source(named:)),
              let fingerprint = original["contents"] as? String
        else { throw damaged }
        let backup = original["backup"]
        guard backup == nil || backup is String else { throw damaged }
        let switchTo = list["switch"]
        guard switchTo == nil || (switchTo as? String).flatMap(SharpSize.init) != nil else { throw damaged }
        var switchFrom: SwitchOrigin?
        if let value = list["switchFrom"] {
            guard let origin = value as? [String: Any],
                  let size = (origin["size"] as? String).flatMap(SharpSize.init),
                  let pixels = (origin["pixels"] as? String).flatMap(SharpSize.init),
                  let serialNumber = (origin["serial"] as? Int).flatMap(UInt32.init(exactly:)),
                  let user = (origin["user"] as? Int).flatMap(UInt32.init(exactly:))
            else { throw damaged }
            switchFrom = SwitchOrigin(size: size, pixels: pixels, serialNumber: serialNumber, user: user)
        }
        self.init(
            saved: saved,
            sizes: try sizes("sizes"),
            added: try sizes("added"),
            partners: try sizes("partners").map { .standard(width: $0.width, height: $0.height) },
            offered: try sizes("offered"),
            switchTo: (switchTo as? String).flatMap(SharpSize.init),
            switchFrom: switchFrom,
            original: Original(source: source, backupDigest: backup as? String, fingerprint: fingerprint)
        )
    }

    /// The record as the property list kept in the override.
    var propertyList: [String: Any] {
        var original: [String: Any] = ["source": Self.name(of: self.original.source), "contents": self.original.fingerprint]
        if let backupDigest = self.original.backupDigest { original["backup"] = backupDigest }
        var list: [String: Any] = [
            "version": Self.version,
            "saved": saved,
            "sizes": sizes.map(\.description),
            "added": added.map(\.description),
            "partners": partners.compactMap { $0.pixelSize.map { "\($0.width)x\($0.height)" } },
            "offered": offered.map(\.description),
            "original": original,
        ]
        if let switchTo { list["switch"] = switchTo.description }
        if let switchFrom {
            list["switchFrom"] = [
                "size": switchFrom.size.description,
                "pixels": switchFrom.pixels.description,
                "serial": Int(switchFrom.serialNumber),
                "user": Int(switchFrom.user),
            ] as [String: Any]
        }
        return list
    }

    /// `override` holding this record, in place of any it had.
    public func written(into override: DisplayOverride) -> DisplayOverride {
        var result = override
        var keys = result.otherKeys.dictionary
        keys[Self.key] = propertyList
        result.otherKeys = PropertyListDictionary(keys)
        return result
    }

    /// `override` without a record.
    public static func removed(from override: DisplayOverride) -> DisplayOverride {
        var result = override
        var keys = result.otherKeys.dictionary
        guard keys.removeValue(forKey: key) != nil else { return override }
        result.otherKeys = PropertyListDictionary(keys)
        return result
    }

    /// The SHA-256 of `override`'s contents as Resolute writes them, leaving out a record.
    /// Property-list XML lists keys in order, so equal contents give equal fingerprints
    /// whatever order their keys were read in.
    public static func fingerprint(of override: DisplayOverride) throws -> String {
        var keys = override.otherKeys.dictionary
        keys.merge(override.picture.dictionary) { _, picture in picture }
        keys.removeValue(forKey: key)
        if let name = override.productName, !name.isEmpty {
            keys[DisplayOverride.productNameKey] = name
        }
        let entries = try ScaleResolutionCodec.encode(override.resolutions)
        if !entries.isEmpty {
            keys[DisplayOverride.resolutionsKey] = entries
        }
        return digest(try PropertyListSerialization.data(fromPropertyList: keys, format: .xml, options: 0))
    }

    /// The SHA-256 of `data`, in lowercase hex.
    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func name(of source: OverrideStore.Source) -> String {
        switch source {
        case .installed: "installed"
        case .system: "system"
        case .missing: "missing"
        }
    }

    private static func source(named name: String) -> OverrideStore.Source? {
        switch name {
        case "installed": .installed
        case "system": .system
        case "missing": .missing
        default: nil
        }
    }
}
