import Foundation
import ResoluteKit

/// Presets in the app, kept in the same file `resolute preset` reads and writes.
extension AppModel {
    /// The presets, in their saved order.
    var presets: [Preset] {
        presetLibrary.presets
    }

    /// Whether applying `preset` would change nothing: the Active badge.
    func isActive(_ preset: Preset) -> Bool {
        preset.isActive(on: displays)
    }

    /// Changes the presets file under its lock, then reads it again. Names are picked inside
    /// `change`, so two writers never take the same one.
    @discardableResult
    func updatePresets<T>(_ change: (inout PresetLibrary) throws -> T) throws -> T {
        defer { reloadPresets() }
        return try presetStore.update(change)
    }

    /// Saves every display's mode now, and mirroring, as a preset named `name`, or with a
    /// number after it when the name is taken.
    @discardableResult
    func saveCurrentSetupAsPreset(named name: String = "New Preset") throws -> Preset {
        try saveCurrentSetup(named: name).preset
    }

    /// New Preset from Current Setup, as the panel and the Presets page offer it: saves the
    /// setup as "New Preset" (or "New Preset 2", …). A display the preset could not take in,
    /// such as one in a hidden mode, is named in an alert, as `resolute preset save` warns:
    /// applying the preset leaves that display alone. Returns the preset, or nil when there
    /// was nothing to save or the file could not be written, which an alert says.
    @discardableResult
    func newPresetFromCurrentSetup() -> Preset? {
        do {
            let saved = try saveCurrentSetup(named: "New Preset")
            if !saved.leftOut.isEmpty {
                let missing = saved.leftOut.count == 1 ? saved.leftOut[0].displayName : "\(saved.leftOut.count) displays"
                showError(PresetLeftOutDisplays(leftOut: saved.leftOut), "“\(saved.preset.name)” was saved without \(missing)")
            }
            return saved.preset
        } catch {
            showError(error, "The preset could not be saved")
            return nil
        }
    }

    /// Saves the current setup as a preset and says which displays it left out, and why.
    private func saveCurrentSetup(named name: String) throws -> (preset: Preset, leftOut: [PresetCapture.LeftOut]) {
        refresh()
        let capture = PresetCapture(displays: displays)
        let preset = try updatePresets { library in
            try library.save(capture, named: library.availableName(name), replacing: false).preset
        }
        return (preset, capture.leftOut)
    }

    /// Applies `preset`, asked for from `source`: mirroring first, then each display, with
    /// listed modes only, so nothing needs Keep or Revert. Each change goes to History.
    ///
    /// It is the preset as the file holds it now: `resolute preset` may have changed or
    /// deleted it since the panel, a menu or a shortcut was set up. A file that can't be read
    /// applies nothing, as `resolute preset apply` does.
    func applyPreset(_ chosen: Preset, from source: HistoryEntry.Source = .panel) {
        do {
            try runPreset(chosen, from: source)
        } catch let failure as ChangeFailure {
            showError(failure.reason, failure.title)
        } catch {
            showError(error, "“\(chosen.name)” could not be applied")
        }
    }

    /// Applies `chosen` as `applyPreset(_:from:)` does, and throws a `ChangeFailure` rather
    /// than showing an alert when any of it fails, for Shortcuts. Returns the preset as it
    /// was applied, or nil when it was not tried because a countdown was up.
    @discardableResult
    func runPreset(_ chosen: Preset, from source: HistoryEntry.Source) throws -> Preset? {
        do {
            try loadPresets()
        } catch {
            throw ChangeFailure(title: "“\(chosen.name)” could not be applied", reason: error)
        }
        guard let preset = presets.first(where: { $0.id == chosen.id }) else {
            throw ChangeFailure(
                title: "“\(chosen.name)” could not be applied",
                reason: PresetNotApplied(details: ["It was deleted outside Resolute, such as with resolute preset delete."])
            )
        }
        let before = displays
        guard let result = modeChanges.applyPreset(preset) else { return nil }
        history(from: source).record(result, applying: preset, displays: before)
        refresh()
        if result.hasFailures {
            let failures = result.displays.compactMap { change -> String? in
                if case .failed(let message) = change.outcome { return "\(change.displayName): \(message)" }
                return nil
            }
            throw ChangeFailure(
                title: result.changedAnything ? "“\(preset.name)” was applied only in part" : "“\(preset.name)” could not be applied",
                reason: PresetNotApplied(details: failures)
            )
        } else if result.appliedNothing {
            throw ChangeFailure(
                title: "“\(preset.name)” could not be applied",
                reason: PresetNotApplied(details: ["Nothing in it applies to the displays connected now."])
            )
        }
        return preset
    }
}

/// What went wrong applying a preset, a line for each display.
struct PresetNotApplied: LocalizedError {
    var details: [String]

    var errorDescription: String? { details.joined(separator: "\n") }
}

/// The displays a preset saved from the current setup left out, and why, a line for each.
struct PresetLeftOutDisplays: LocalizedError {
    var leftOut: [PresetCapture.LeftOut]

    var errorDescription: String? { leftOut.map(\.message).joined(separator: "\n") }
}
