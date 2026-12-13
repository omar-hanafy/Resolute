import Foundation
import Testing
@testable import ResoluteApp
@testable import ResoluteKit

/// Runs no script: fails as the installer would for a cancelled password prompt, a file
/// that changed, or another command holding the overrides.
struct FailingRunner: CommandRunning {
    var error: ResoluteError

    func run(_ script: String) async throws {
        throw error
    }
}

/// Sharp Scaling in the app, on the sample built-in display and ASUS PA278QV, with the
/// override files in a staged folder of each test's own. Writes run the installer's real
/// scripts in that folder, or a runner that fails, never with administrator rights.
@MainActor
@Suite struct SharpScalingModelTests {
    let scratch = ScratchDefaults()
    let preferences: Preferences
    let errors = ShownErrors()
    let shell = RecordingShell()
    let root: URL
    let service: FakeDisplayService
    let model: AppModel

    static let native = SharpSize(width: 2560, height: 1440)
    static let sizes = SharpScalingGallery.designSizes
    static let asus = SampleDisplays.asusPA278QV.display
    static let builtIn = SampleDisplays.builtInRetina.display

    var sharp: SharpScalingModel { model.sharpScaling }

    init() throws {
        preferences = Preferences(defaults: scratch.defaults)
        root = FileManager.default.temporaryDirectory
            .appending(path: "ResoluteSharpScalingTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        service = FakeDisplayService(displays: [Self.builtIn, Self.asus])
        model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        model.shell = shell
    }

    static func makeModel(
        service: FakeDisplayService, preferences: Preferences, errors: ShownErrors, root: URL, answers: TrialAnswers = TrialAnswers()
    ) -> AppModel {
        let model = AppModelTests.makeModel(service: service, preferences: preferences, answers: answers, errors: errors, overridesRoot: root)
        model.sharpScaling.drawingLimit = DrawingLimit(width: 6144)
        // The staged files are saved after this Mac started; only a reconnect counts.
        model.sharpScaling.systemStart = nil
        model.sharpScaling.reload()
        return model
    }

    /// The display as the app model has it now.
    func asus() throws -> Display {
        try #require(model.displays.first { $0.id == Self.asus.id })
    }

    /// Writes the design's sizes as the ASUS's override, as setup does. A switch is asked
    /// for the ASUS as it is in `Self.asus`, unless `switchFrom` says otherwise.
    func stageSetup(
        sizes: [SharpSize] = sizes, switchTo: SharpSize? = nil,
        switchFrom: SharpScalingRecord.SwitchOrigin? = SharpScalingRecord.SwitchOrigin(asus),
        saved: Date = Date().addingTimeInterval(-60)
    ) throws {
        try Self.stageSetup(at: root, sizes: sizes, switchTo: switchTo, switchFrom: switchFrom, saved: saved)
        sharp.reload()
    }

    static func stageSetup(
        at root: URL, for display: Display = asus, sizes: [SharpSize] = sizes, switchTo: SharpSize?,
        switchFrom: SharpScalingRecord.SwitchOrigin?, saved: Date = Date().addingTimeInterval(-60)
    ) throws {
        let key = OverrideKey(display: display)
        let file = try OverrideStore(locations: .staged(at: root)).editableFile(for: key)
        let setup = try SharpScalingSetup(file: file, sizes: sizes, offered: [], switchTo: switchTo, switchFrom: switchFrom, now: saved)
        let url = OverrideLocations.staged(at: root).userFile(for: key)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try setup.override.propertyListData().write(to: url)
    }

    /// The listed mode of `display` with these sizes in points and pixels, at its fastest rate.
    static func mode(of display: Display, width: Int, pixelWidth: Int) throws -> DisplayMode {
        let modes = display.modes.filter { $0.width == width && $0.pixelWidth == pixelWidth && $0.origin == .system }
        return try #require(modes.max { $0.refreshRate < $1.refreshRate })
    }

    /// Unplugs the ASUS and plugs it back in, offering the sharp modes for `offered`.
    func reconnect(offering offered: [SharpSize], current: Int32? = nil) {
        service.set([Self.builtIn])
        model.displaysDidChange()
        var display = SharpScalingGallery.withSharpModes(Self.asus, sizes: offered)
        if let current { display.currentModeID = current }
        service.set([Self.builtIn, display])
        model.displaysDidChange()
    }

    var installedFile: URL {
        OverrideLocations.staged(at: root).userFile(for: OverrideKey(display: Self.asus))
    }

    // MARK: - The offer

    @Test func offersSharpScalingOnlyToAStandardDisplayWithoutIt() throws {
        let offer = try #require(sharp.offer(for: asus()))
        #expect(offer == SharpScalingModel.Offer(
            title: "Sharper text on this display",
            message: "Add Retina-style sizes, from Larger Text to More Space, like a 5K display.",
            actionTitle: "Set Up Sharp Scaling…"
        ))
        #expect(sharp.offer(for: Self.builtIn) == nil)
        #expect(sharp.stage(for: Self.builtIn) == nil)
        guard case .off(let plan)? = sharp.stage(for: try asus()) else {
            Issue.record("expected the page before setup")
            return
        }
        #expect(plan.sizes == Self.sizes)
        #expect(sharp.placement(for: try asus()) == .section)
        #expect(!sharp.isSharp(try asus()))
    }

    @Test func closingTheOfferHidesItForThatDisplayFromNowOn() throws {
        sharp.dismissOffer(for: try asus())
        #expect(sharp.offer(for: try asus()) == nil)
        #expect(preferences.dismissedSharpScalingOffers == [OverrideKey(display: Self.asus).relativePath])
        // The page still offers setup; only the panel's offer is gone.
        #expect(sharp.plan(for: try asus()) != nil)
        let relaunched = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        #expect(relaunched.sharpScaling.offer(for: try asus()) == nil)
    }

    @Test func setUpOpensTheDisplaysPageWithTheSheet() throws {
        sharp.startSetup(for: try asus())
        #expect(shell.windows == [.display(.id(Self.asus.id), tab: .resolution)])
        #expect(sharp.setupRequest == Self.asus.id)
    }

    /// Set Up Sharp Scaling… while a countdown is up opens nothing, and leaves no request
    /// that would open the sheet unasked on a later visit.
    @Test func setUpDoesNothingWhileACountdownIsUp() throws {
        let answers = TrialAnswers()
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root, answers: answers)
        model.shell = shell
        let asus = try asus()
        answers.whileAsking = { model.sharpScaling.startSetup(for: asus) }
        let builtIn = try #require(model.displays.first { $0.id == Self.builtIn.id })
        let other = try #require(builtIn.modes.first { $0.modeID != builtIn.currentModeID })
        model.apply(modeID: other.modeID, to: builtIn.id, needsConfirmation: true)
        #expect(model.sharpScaling.setupRequest == nil)
        #expect(shell.windows.isEmpty)
    }

    @Test func offersNothingOnceSetUp() throws {
        try stageSetup()
        #expect(sharp.offer(for: try asus()) == nil)
        #expect(sharp.plan(for: try asus()) == nil)
    }

    // MARK: - States

    @Test func waitsForAReconnectThenIsReady() throws {
        try stageSetup()
        guard case .waiting(let status)? = sharp.stage(for: try asus()) else {
            Issue.record("expected waiting")
            return
        }
        #expect(status.saved == Self.sizes)
        #expect(sharp.headerBadge(for: try asus()) == "Sharp Scaling saved")
        #expect(sharp.banner(for: try asus())?.text.title == "Reconnect ASUS PA278QV to finish")

        reconnect(offering: Self.sizes)
        guard case .ready? = sharp.stage(for: try asus()) else {
            Issue.record("expected ready")
            return
        }
        #expect(sharp.placement(for: try asus()) == .row)
        #expect(sharp.headerBadge(for: try asus()) == "Sharp Scaling")
        // Still at 1×: no switch was asked for, so the banner offers the sharp version.
        #expect(!sharp.isSharp(try asus()))
        let banner = try #require(sharp.banner(for: try asus()))
        #expect(banner.text.message == "macOS accepted all 5 sizes. ASUS PA278QV still uses 2560 × 1440 at 1×.")
        #expect(banner.action == .useSharpVersion)
        #expect(service.changes.isEmpty)
    }

    /// A mode change on a display that stayed connected is no reconnect: macOS hasn't read
    /// the file, so a size it doesn't offer yet isn't skipped.
    @Test func keepsWaitingThroughAChangeThatIsNoReconnect() throws {
        try stageSetup()
        try service.apply(modeID: 4, to: Self.asus.id, scope: .session)
        model.displaysDidChange()
        guard case .waiting? = sharp.stage(for: try asus()) else {
            Issue.record("expected waiting")
            return
        }
    }

    @Test func namesTheSizesMacOSSkippedAfterTheReconnect() throws {
        try stageSetup()
        reconnect(offering: Array(Self.sizes.dropLast()))
        guard case .partial(let status)? = sharp.stage(for: try asus()) else {
            Issue.record("expected partial")
            return
        }
        #expect(status.skipped == [Self.native])
        let banner = try #require(sharp.banner(for: try asus()))
        #expect(banner.text.title == "macOS added 4 of 5 sizes")
        #expect(banner.action == .removeSkippedSizes)
        #expect(banner.tone == .warning)
    }

    @Test func isSharpOnlyInASizeSharpScalingAdded() throws {
        try stageSetup()
        reconnect(offering: Self.sizes)
        let display = try asus()
        let sharpNative = try #require(display.modes.first { Self.native.isDrawn(by: $0) && $0.refreshRate == 75 })
        model.apply(sharpNative, to: display, from: .window)
        model.displaysDidChange()
        #expect(sharp.isSharp(try asus()))
        let oneX = try #require(display.modes.first { $0.modeID == 4 })
        model.apply(oneX, to: try asus(), from: .window)
        #expect(!sharp.isSharp(try asus()))
    }

    // MARK: - Remove… on the Resolution tab

    /// The Sharp Scaling row, with Remove…, is in the tab's group whenever the sizes are in
    /// use: under the stops of a display with sizes to step through, and under the Resolution
    /// pop-up of one without.
    @Test func keepsTheSharpScalingRowWhateverTheDisplayOffers() {
        #expect(ResolutionChoices.groupRows(hasStops: true, sharpScaling: .row) == [.sharpScaling, .refreshRate])
        #expect(ResolutionChoices.groupRows(hasStops: false, sharpScaling: .row) == [.resolution, .sharpScaling, .refreshRate])
        #expect(ResolutionChoices.groupRows(hasStops: true, sharpScaling: nil) == [.refreshRate])
        #expect(ResolutionChoices.groupRows(hasStops: false, sharpScaling: .section) == [.resolution, .refreshRate])
    }

    /// One sharp size makes no Larger Text ↔ More Space, so the page keeps the Resolution
    /// pop-up. Remove… is there all the same, also after a relaunch, when no banner is.
    @Test func offersRemoveForASingleSharpSize() async throws {
        let shown = try asus()
        #expect(await sharp.turnOn(for: shown, sizes: [Self.native], switchTo: nil))
        reconnect(offering: [Self.native])
        var display = try asus()
        #expect(sharp.placement(for: display) == .row)
        #expect(model.stops(for: display) == nil)
        #expect(ResolutionChoices.groupRows(hasStops: false, sharpScaling: sharp.placement(for: display)).contains(.sharpScaling))

        let relaunched = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        display = try #require(relaunched.displays.first { $0.id == Self.asus.id })
        #expect(relaunched.sharpScaling.banner(for: display) == nil)
        let rows = ResolutionChoices.groupRows(
            hasStops: relaunched.stops(for: display) != nil, sharpScaling: relaunched.sharpScaling.placement(for: display)
        )
        #expect(rows == [.resolution, .sharpScaling, .refreshRate])
        #expect(await relaunched.sharpScaling.turnOff(for: display))
        #expect(!FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false)))
    }

    /// macOS kept one of the five sizes, and Remove Skipped Sizes left that one.
    @Test func offersRemoveOnceTheSkippedSizesLeaveOne() async throws {
        try stageSetup()
        reconnect(offering: [Self.sizes[0]])
        let partial = try asus()
        #expect(sharp.banner(for: partial)?.action == .removeSkippedSizes)
        #expect(await sharp.removeSkippedSizes(on: partial))
        let display = try asus()
        let rows = ResolutionChoices.groupRows(hasStops: model.stops(for: display) != nil, sharpScaling: sharp.placement(for: display))
        #expect(rows == [.resolution, .sharpScaling, .refreshRate])
    }

    // MARK: - The switch after the reconnect

    @Test func switchesToTheSharpSizeOnceAfterTheReconnect() throws {
        try stageSetup(switchTo: Self.native)
        #expect(service.changes.isEmpty)
        reconnect(offering: Self.sizes)

        let display = try asus()
        let sharpNative = try #require(display.modes.first { Self.native.isDrawn(by: $0) && $0.refreshRate == 75 })
        #expect(service.changes.map(\.modeID) == [sharpNative.modeID])
        #expect(sharp.isSharp(display))
        let activity = try #require(sharp.activity)
        #expect(activity.title == "ASUS PA278QV → 2560 × 1440 sharp")
        #expect(activity.detail(now: activity.date) == "Sharp Scaling is ready · just now")
        #expect(activity.symbol == .sparkles)
        #expect(sharp.banner(for: display)?.text.message
            == "macOS accepted all 5 sizes, and ASUS PA278QV now uses the sharp 2560 × 1440. System Settings › Displays lists the same sizes.")
        #expect(model.historyEntries.count == 1)

        // The person goes back to 1×; another reconnect doesn't switch again.
        let oneX = try #require(display.modes.first { $0.modeID == 1 })
        model.apply(oneX, to: display, from: .window)
        model.displaysDidChange()
        #expect(sharp.activity == nil)
        reconnect(offering: Self.sizes, current: 1)
        #expect(service.changes.map(\.modeID) == [sharpNative.modeID, 1])
    }

    /// The ASUS reconnects while a countdown is up on the built-in display, when the
    /// coordinator turns switches away: the switch is made once that countdown is over,
    /// rather than marked done and lost.
    @Test func switchesOnceTheCountdownUpWhenItCameDueIsOver() throws {
        let answers = TrialAnswers()
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root, answers: answers)
        try stageSetup(switchTo: Self.native)
        model.sharpScaling.reload()
        let reconnected = SharpScalingGallery.withSharpModes(Self.asus, sizes: Self.sizes)
        let service = service
        answers.whileAsking = {
            service.set([Self.builtIn])
            model.displaysDidChange()
            service.set([Self.builtIn, reconnected])
            model.displaysDidChange()
        }
        let builtIn = try #require(model.displays.first { $0.id == Self.builtIn.id })
        let other = try #require(builtIn.modes.first { $0.modeID != builtIn.currentModeID })
        model.apply(modeID: other.modeID, to: builtIn.id, needsConfirmation: true)
        #expect(!service.changes.contains { $0.displayID == Self.asus.id })

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let asus = try #require(model.displays.first { $0.id == Self.asus.id })
        let sharpNative = try #require(asus.modes.first { Self.native.isDrawn(by: $0) && $0.refreshRate == 75 })
        #expect(service.changes.filter { $0.displayID == Self.asus.id }.map(\.modeID) == [sharpNative.modeID])
        #expect(model.sharpScaling.isSharp(asus))
    }

    @Test func undoGoesBackToTheModeBeforeTheSwitch() throws {
        try stageSetup(switchTo: Self.native)
        reconnect(offering: Self.sizes)
        #expect(sharp.activity != nil)
        sharp.undoActivity()
        #expect(try asus().currentModeID == 1)
        #expect(sharp.activity == nil)
        #expect(!sharp.isSharp(try asus()))
    }

    @Test func switchesToTheNearestSizeMacOSOffersWhenItSkippedTheOneAskedFor() throws {
        try stageSetup(switchTo: Self.native)
        reconnect(offering: Array(Self.sizes.dropLast()))
        let current = try #require(try asus().currentMode)
        #expect(current.isHiDPI)
        #expect(SharpSize(current) == SharpSize(width: 2304, height: 1296))
        #expect(current.refreshRate == 75)
    }

    // MARK: - Which display gets the switch, and when not

    /// Two identical monitors share one override file. Setup from the second one, at
    /// 1920 × 1080, switches that one to the sharp 1920 × 1080 after both reconnect, and
    /// leaves the first, which comes first in the app's order, as it is.
    @Test func switchesTheDisplayItWasAskedForAmongIdenticalOnes() async throws {
        var first = Self.asus
        first.serialNumber = 111
        var second = first
        second.id = 4
        second.serialNumber = 222
        second.currentModeID = try Self.mode(of: second, width: 1920, pixelWidth: 1920).modeID
        let service = FakeDisplayService(displays: [Self.builtIn, first, second])
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        let shown = try #require(model.displays.first { $0.id == second.id })
        let choice = SharpScalingSetupChoice(plan: try #require(model.sharpScaling.plan(for: shown)), current: shown.currentMode)
        #expect(choice.switchTo == SharpSize(width: 1920, height: 1080))
        #expect(await model.sharpScaling.turnOn(for: shown, sizes: choice.sizes, switchTo: choice.switchTo))

        service.set([Self.builtIn])
        model.displaysDidChange()
        let secondBack = SharpScalingGallery.withSharpModes(second, sizes: Self.sizes)
        service.set([Self.builtIn, SharpScalingGallery.withSharpModes(first, sizes: Self.sizes), secondBack])
        model.displaysDidChange()

        let sharp = try Self.mode(of: secondBack, width: 1920, pixelWidth: 3840)
        let expected = [FakeDisplayService.Change(displayID: second.id, modeID: sharp.modeID, scope: .permanent)]
        #expect(service.changes == expected)
        #expect(model.sharpScaling.activity?.displayID == second.id)
        let firstNow = try #require(model.displays.first { $0.id == first.id })
        #expect(firstNow.currentModeID == first.currentModeID)
        // Once: another reconnect switches neither.
        model.displaysDidChange()
        #expect(service.changes.count == 1)
    }

    /// Identical monitors that report no serial number can't be told apart by name, but the
    /// one that was asked still uses the mode it used then.
    @Test func switchesTheOneIdenticalDisplayThatStillUsesTheModeItWasAskedIn() async throws {
        let first = Self.asus
        var second = first
        second.id = 4
        second.currentModeID = try Self.mode(of: second, width: 1920, pixelWidth: 1920).modeID
        let service = FakeDisplayService(displays: [Self.builtIn, first, second])
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        let shown = try #require(model.displays.first { $0.id == second.id })
        #expect(await model.sharpScaling.turnOn(for: shown, sizes: Self.sizes, switchTo: SharpSize(width: 1920, height: 1080)))

        let secondBack = SharpScalingGallery.withSharpModes(second, sizes: Self.sizes)
        service.set([Self.builtIn])
        model.displaysDidChange()
        service.set([Self.builtIn, SharpScalingGallery.withSharpModes(first, sizes: Self.sizes), secondBack])
        model.displaysDidChange()
        #expect(service.changes.map(\.displayID) == [second.id])
    }

    /// Two identical monitors in the same mode, with nothing to tell them apart: Resolute
    /// doesn't guess. Each page still offers the sharp version of its size.
    @Test func switchesNeitherOfTwoIdenticalDisplaysItCantTellApart() async throws {
        let first = Self.asus
        var second = first
        second.id = 4
        let service = FakeDisplayService(displays: [Self.builtIn, first, second])
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        let shown = try #require(model.displays.first { $0.id == second.id })
        #expect(await model.sharpScaling.turnOn(for: shown, sizes: Self.sizes, switchTo: Self.native))

        service.set([Self.builtIn])
        model.displaysDidChange()
        service.set([
            Self.builtIn, SharpScalingGallery.withSharpModes(first, sizes: Self.sizes),
            SharpScalingGallery.withSharpModes(second, sizes: Self.sizes),
        ])
        model.displaysDidChange()
        #expect(service.changes.isEmpty)
        let back = try #require(model.displays.first { $0.id == second.id })
        #expect(model.sharpScaling.banner(for: back)?.action == .useSharpVersion)
        // Not later either, when only one of them still uses that mode.
        let other = try #require(model.displays.first { $0.id == first.id })
        let fullHD = try Self.mode(of: other, width: 1920, pixelWidth: 1920)
        model.apply(fullHD, to: other, from: .window)
        model.displaysDidChange()
        #expect(service.changes.map(\.displayID) == [first.id])
    }

    /// Resolute was not running when the display came back with its sizes, and the person
    /// chose a size themselves. The next launch leaves it, and so does a later change back.
    @Test func leavesAModeChosenSinceSetup() throws {
        try Self.stageSetup(
            at: root, switchTo: Self.native, switchFrom: SharpScalingRecord.SwitchOrigin(Self.asus),
            saved: Date().addingTimeInterval(-3 * 86_400)
        )
        var ready = SharpScalingGallery.withSharpModes(Self.asus, sizes: Self.sizes)
        ready.currentModeID = try Self.mode(of: ready, width: 1920, pixelWidth: 3840).modeID
        let service = FakeDisplayService(displays: [Self.builtIn, ready])
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        model.displaysDidChange()
        #expect(service.changes.isEmpty)
        #expect(model.sharpScaling.activity == nil)

        let display = try #require(model.displays.first { $0.id == Self.asus.id })
        let asked = try #require(display.modes.first { $0.modeID == Self.asus.currentModeID })
        model.apply(asked, to: display, from: .window)
        model.displaysDidChange()
        #expect(service.changes.map(\.modeID) == [asked.modeID])
    }

    /// A setup that doesn't say which display its switch was asked for, or in which mode, as
    /// a build before 0.4.0 wrote it: the switch is left to the person.
    @Test func leavesASwitchThatDoesNotSayWhatItWasAskedFor() throws {
        try stageSetup(switchTo: Self.native, switchFrom: nil)
        reconnect(offering: Self.sizes)
        #expect(service.changes.isEmpty)
        let back = try asus()
        #expect(sharp.banner(for: back)?.action == .useSharpVersion)
    }

    /// The hidden mode a person tried made the display drop and come back with its sizes, and
    /// the person kept that mode: it stays.
    @Test func leavesAModeKeptWhileTheSwitchWaited() throws {
        let (model, service, hidden) = try trialDuringWhichTheSizesArrive(keeps: true)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        #expect(service.currentModeID(of: Self.asus.id) == hidden)
        #expect(service.changes.map(\.modeID).allSatisfy { $0 == hidden })
        #expect(model.sharpScaling.activity == nil)
    }

    /// The same trial, not kept: the display is back in the mode it was asked in, so the
    /// switch is made once the countdown is over.
    @Test func switchesAfterATrialThatWasNotKept() throws {
        let (model, service, hidden) = try trialDuringWhichTheSizesArrive(keeps: false)
        let asked = try #require(Self.asus.currentModeID)
        #expect(service.currentModeID(of: Self.asus.id) == asked)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let asus = try #require(model.displays.first { $0.id == Self.asus.id })
        let sharpNative = try #require(asus.modes.first { Self.native.isDrawn(by: $0) && $0.refreshRate == 75 })
        let expected: [Int32] = [hidden, asked, sharpNative.modeID]
        #expect(service.changes.map(\.modeID) == expected)
        #expect(model.sharpScaling.isSharp(asus))
    }

    /// Sets Sharp Scaling up with the switch, then tries a hidden mode on the ASUS, which
    /// drops and comes back with the sharp sizes during the countdown. Returns once the
    /// question is answered.
    func trialDuringWhichTheSizesArrive(keeps: Bool) throws -> (AppModel, FakeDisplayService, Int32) {
        let hidden: Int32 = 900
        var asus = Self.asus
        asus.modes.append(DisplayMode(
            modeID: hidden, privateIndex: 899, width: 3200, height: 1800, pixelWidth: 3200, pixelHeight: 1800,
            refreshRate: 60, bitsPerSample: 8, ioFlags: DisplayMode.Flag.valid, origin: .hidden
        ))
        try Self.stageSetup(at: root, switchTo: Self.native, switchFrom: SharpScalingRecord.SwitchOrigin(asus))
        let service = FakeDisplayService(displays: [Self.builtIn, asus])
        let answers = TrialAnswers()
        answers.keeps = keeps
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root, answers: answers)
        var reconnected = SharpScalingGallery.withSharpModes(asus, sizes: Self.sizes)
        reconnected.currentModeID = hidden
        answers.whileAsking = {
            service.set([Self.builtIn])
            model.displaysDidChange()
            service.set([Self.builtIn, reconnected])
            model.displaysDidChange()
        }
        model.apply(modeID: hidden, to: asus.id, needsConfirmation: true)
        let outcome: TrialOutcome = keeps ? .kept : .switchedBack
        #expect(answers.outcomes == [outcome])
        return (model, service, hidden)
    }

    /// A request from `resolute` has its question up, for a hidden mode that made the ASUS
    /// drop and come back with its sizes, in the mode it used before. Nothing goes over a
    /// Keep/Revert question, so the switch waits for the answer and is made after it.
    @Test func switchesOnceARequestFromTheCommandLineIsAnswered() async throws {
        try stageSetup(switchTo: Self.native)
        let screen = FakeTrialScreen()
        let requests = screen.requests(clock: TrialTestClock())
        model.agentRequests = requests
        let request = ConfirmHiddenModeRequest(
            display: .init(
                name: Self.asus.name, id: Self.asus.id, vendorID: Self.asus.vendorID, productID: Self.asus.productID,
                serialNumber: Self.asus.serialNumber
            ),
            mode: "3200 × 1800", modeID: 900, previousMode: "2560 × 1440", previousModeID: 1, trialSeconds: 15,
            requester: Requester(agent: "Claude Code", app: "Terminal")
        )
        let answer = Task { await requests.answer(request) }
        let dialog = try await screen.dialog()
        #expect(requests.isAsking)
        reconnect(offering: Self.sizes)
        let back = try asus()
        #expect(sharp.banner(for: back)?.action == .useSharpVersion)
        #expect(service.changes.isEmpty)

        dialog.revert()
        _ = await answer.value
        let deadline = ContinuousClock.now + .seconds(30)
        while service.changes.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let display = try asus()
        let sharpNative = try #require(display.modes.first { Self.native.isDrawn(by: $0) && $0.refreshRate == 75 })
        let expected = [FakeDisplayService.Change(displayID: Self.asus.id, modeID: sharpNative.modeID, scope: .permanent)]
        #expect(service.changes == expected)
        #expect(sharp.isSharp(display))
        withExtendedLifetime(requests) {}
    }

    /// The ASUS comes back while it mirrors the built-in display, at the size mirroring
    /// gives it. That is not a size the person chose for it, and no moment to switch it:
    /// the switch waits until mirroring is over and is made then.
    @Test func waitsToSwitchUntilMirroringIsOver() throws {
        try stageSetup(switchTo: Self.native)
        var mirrored = SharpScalingGallery.withSharpModes(Self.asus, sizes: Self.sizes)
        mirrored.isInMirrorSet = true
        mirrored.currentModeID = try Self.mode(of: mirrored, width: 1920, pixelWidth: 1920).modeID
        service.set([Self.builtIn])
        model.displaysDidChange()
        service.set([Self.builtIn, mirrored])
        model.displaysDidChange()
        #expect(service.changes.isEmpty)

        service.set([Self.builtIn, SharpScalingGallery.withSharpModes(Self.asus, sizes: Self.sizes)])
        model.displaysDidChange()
        let display = try asus()
        #expect(sharp.isSharp(display))
        #expect(service.changes.count == 1)
    }

    /// Another user of this Mac set Sharp Scaling up with the switch. The file is there for
    /// everyone, but the switch is theirs: this user's display stays as it is, and the page
    /// offers the sharp size.
    @Test func leavesASwitchAnotherUserAskedFor() throws {
        let other = SharpScalingRecord.SwitchOrigin.currentUser() &+ 1
        try stageSetup(switchTo: Self.native, switchFrom: SharpScalingRecord.SwitchOrigin(Self.asus, user: other))
        reconnect(offering: Self.sizes)
        #expect(service.changes.isEmpty)
        let display = try asus()
        #expect(!sharp.isSharp(display))
        #expect(sharp.banner(for: display)?.action == .useSharpVersion)
        #expect(sharp.activity == nil)
    }

    /// `resolute scaling on --switch`, run again after the reconnect while Resolute was not
    /// running, made the switch itself, and the person went back since. History, which the
    /// command shares with the app, says so, and the app doesn't switch again.
    @Test func leavesASwitchTheCommandLineMadeItself() throws {
        let saved = Date().addingTimeInterval(-3_600)
        try Self.stageSetup(at: root, switchTo: Self.native, switchFrom: SharpScalingRecord.SwitchOrigin(Self.asus), saved: saved)
        let ready = SharpScalingGallery.withSharpModes(Self.asus, sizes: Self.sizes)
        let sharpNative = try Self.mode(of: ready, width: 2560, pixelWidth: 5120)
        let support = SupportLocations(root: root.appending(path: "Support", directoryHint: .isDirectory))
        try HistoryStore(locations: support).append(HistoryEntry(
            date: saved.addingTimeInterval(600), source: .terminal(app: "Terminal"),
            change: .mode(.init(display: ready, to: sharpNative)), outcome: .applied
        ))
        let service = FakeDisplayService(displays: [Self.builtIn, ready])
        let model = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        model.displaysDidChange()
        #expect(service.changes.isEmpty)
        #expect(model.historyEntries.count == 1)
    }

    @Test func remembersEachSetupItSwitchedFor() {
        let key = OverrideKey(display: Self.asus)
        let saved = Date(timeIntervalSince1970: 1_790_000_000)
        let log = SharpScalingSwitchLog(defaults: scratch.defaults)
        #expect(!log.hasSwitched(key, saved: saved))
        log.markSwitched(key, saved: saved)
        // Read back as a property list keeps it: to the second.
        #expect(SharpScalingSwitchLog(defaults: scratch.defaults).hasSwitched(key, saved: saved.addingTimeInterval(0.4)))
        #expect(!SharpScalingSwitchLog(defaults: scratch.defaults).hasSwitched(key, saved: saved.addingTimeInterval(60)))
    }

    // MARK: - Writing

    @Test func addWritesTheSizesThroughTheInstaller() async throws {
        sharp.setupRequest = Self.asus.id
        let written = await sharp.turnOn(for: try asus(), sizes: Self.sizes, switchTo: Self.native)
        #expect(written)
        #expect(errors.titles.isEmpty)
        #expect(sharp.setupRequest == nil)
        #expect(sharp.working == nil)
        let installed = try #require(try OverrideStore(locations: .staged(at: root)).installedOverride(for: OverrideKey(display: Self.asus)))
        let record = try #require(try SharpScalingRecord(in: installed))
        #expect(record.sizes == Self.sizes)
        #expect(record.switchTo == Self.native)
        guard case .waiting? = sharp.stage(for: try asus()) else {
            Issue.record("expected waiting")
            return
        }
    }

    /// One administrator prompt at a time: nothing is written while the window's editors
    /// save an override, and the alert says why, as the editors' notice does.
    @Test func writesNothingWhileTheWindowSavesAnOverride() async throws {
        sharp.isEditorWriting = { true }
        let written = await sharp.turnOn(for: try asus(), sizes: Self.sizes, switchTo: Self.native)
        #expect(!written)
        #expect(!FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false)))
        #expect(errors.titles == ["Sharp Scaling could not be set up"])
        #expect(errors.messages == ["Another override is being written. Try again once it has finished."])
    }

    /// While one display's setup waits for the administrator password, another display's
    /// change writes nothing, and says why.
    @Test func changesNoOtherDisplayWhileOneSetupIsWritten() async throws {
        let gate = Gate()
        sharp.installer = OverrideInstaller(locations: .staged(at: root), runner: GatedRunner(gate: gate))
        let asus = try asus()
        let builtIn = try #require(model.displays.first { $0.id == Self.builtIn.id })
        let sharp = sharp
        let writing = Task { await sharp.turnOn(for: asus, sizes: Self.sizes, switchTo: nil) }
        for _ in 0..<1000 where sharp.working == nil { await Task.yield() }
        #expect(sharp.working == Self.asus.id)

        #expect(!(await sharp.turnOff(for: builtIn)))
        #expect(errors.titles == ["Sharp Scaling could not be removed"])
        #expect(errors.messages == ["Another override is being written. Try again once it has finished."])

        await gate.open()
        #expect(await writing.value)
    }

    /// The other way round: while Sharp Scaling writes, behind the administrator password,
    /// the window's editors save nothing, and quitting, which asks them, is refused.
    @Test func holdsTheWindowsSavesWhileItWrites() async throws {
        let gate = Gate()
        let locations = OverrideLocations.staged(at: root)
        sharp.installer = OverrideInstaller(locations: locations, runner: GatedRunner(gate: gate))
        let editors = DisplayEditors(
            model: model, store: OverrideStore(locations: locations),
            installer: OverrideInstaller(locations: locations, runner: ShellCommandRunner()), icons: DisplayEditorsTests.everyIcon
        )
        let editor = editors.editor(for: OverrideKey(display: Self.builtIn))
        #expect(editor.add(.hiDPI(width: 1600, height: 900, flags: .standard)) == nil)
        let asus = try asus()
        let sharp = sharp
        let writing = Task { await sharp.turnOn(for: asus, sizes: Self.sizes, switchTo: nil) }
        for _ in 0..<1000 where sharp.working == nil { await Task.yield() }
        #expect(sharp.working == Self.asus.id)
        #expect(editors.isWorking)
        await editors.save(editor)
        #expect(editor.hasChanges)

        await gate.open()
        #expect(await writing.value)
        #expect(!editors.isWorking)
    }

    /// The display is unplugged and plugged back in while the administrator password is
    /// asked for. It read the file from before, so the sizes still wait for a reconnect:
    /// they were not skipped. The next reconnect counts as ever.
    @Test func keepsWaitingAfterAReconnectDuringThePasswordPrompt() async throws {
        let gate = Gate()
        sharp.installer = OverrideInstaller(locations: .staged(at: root), runner: GatedRunner(gate: gate))
        let asus = try asus()
        let sharp = sharp
        let writing = Task { await sharp.turnOn(for: asus, sizes: Self.sizes, switchTo: nil) }
        for _ in 0..<1000 where sharp.working == nil { await Task.yield() }
        #expect(sharp.working == Self.asus.id)
        reconnect(offering: [])
        await gate.open()
        #expect(await writing.value)

        let saved = try self.asus()
        #expect(sharp.headerBadge(for: saved) == "Sharp Scaling saved")
        #expect(sharp.banner(for: saved)?.text.title == "Reconnect ASUS PA278QV to finish")
        // After the save, a reconnect that brings none of the sizes means macOS skipped them.
        reconnect(offering: [])
        let back = try self.asus()
        #expect(sharp.banner(for: back)?.text.title == "macOS added none of the 5 sizes")
    }

    /// macOS added none of the sizes after the reconnect. The page says so, and says the
    /// same after a relaunch, though only the launch before saw the display connect.
    @Test func saysAfterARelaunchTooThatMacOSSkippedEverySize() throws {
        sharp.connections = SharpScalingConnectionLog(defaults: scratch.defaults)
        try stageSetup()
        reconnect(offering: [])
        let back = try asus()
        #expect(sharp.banner(for: back)?.text.title == "macOS added none of the 5 sizes")

        let relaunched = Self.makeModel(service: service, preferences: preferences, errors: errors, root: root)
        relaunched.sharpScaling.connections = SharpScalingConnectionLog(defaults: scratch.defaults)
        relaunched.sharpScaling.reload()
        let display = try #require(relaunched.displays.first { $0.id == Self.asus.id })
        let banner = try #require(relaunched.sharpScaling.banner(for: display))
        #expect(banner.text.title == "macOS added none of the 5 sizes")
        #expect(banner.action == .remove)
    }

    @Test func remembersWhenADisplayLastConnected() {
        let key = OverrideKey(display: Self.asus)
        let seen = Date(timeIntervalSince1970: 1_790_000_000.25)
        let log = SharpScalingConnectionLog(defaults: scratch.defaults)
        #expect(log.lastConnection(of: key) == nil)
        log.noteConnection(of: key, at: seen)
        #expect(SharpScalingConnectionLog(defaults: scratch.defaults).lastConnection(of: key) == seen)
        // A new file has not been read by a display that connected before it.
        log.forgetConnection(of: key)
        #expect(SharpScalingConnectionLog(defaults: scratch.defaults).lastConnection(of: key) == nil)
    }

    /// What the page says Remove… does is what it does: the file from before goes back, or
    /// the rest of the file stays, because it changed since or because its backup is gone.
    @Test func tellsWhyRemovingKeepsTheRestOfTheFile() async throws {
        let key = OverrideKey(display: Self.asus)
        let locations = OverrideLocations.staged(at: root)
        let before = DisplayOverride(key: key, productName: "Studio", resolutions: [.standard(width: 2048, height: 1080)], isNew: false)
        try FileManager.default.createDirectory(at: installedFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try before.propertyListData().write(to: installedFile)
        sharp.reload()
        let display = try asus()
        #expect(await sharp.turnOn(for: display, sizes: Self.sizes, switchTo: nil))
        #expect(sharp.states[Self.asus.id]?.keepsRestOfFile == nil)

        // Another tool renames the display in the file.
        let withSizes = try Data(contentsOf: installedFile)
        var edited = try DisplayOverride(key: key, propertyList: withSizes)
        edited.productName = "Renamed"
        try edited.propertyListData().write(to: installedFile)
        sharp.reload()
        #expect(sharp.states[Self.asus.id]?.keepsRestOfFile == .changedSince)

        // The file is as setup left it, but the backup from before it is gone.
        try withSizes.write(to: installedFile)
        try FileManager.default.removeItem(at: locations.backupRoot)
        sharp.reload()
        #expect(sharp.states[Self.asus.id]?.keepsRestOfFile == .backupMissing)
    }

    // MARK: - Changes made outside the app

    /// A writer as `resolute scaling` uses one, on the same override files.
    var commandLine: SharpScalingWriter {
        let locations = OverrideLocations.staged(at: root)
        return SharpScalingWriter(
            store: OverrideStore(locations: locations), installer: OverrideInstaller(locations: locations, runner: ShellCommandRunner())
        )
    }

    /// `resolute scaling on` and `off` while the app runs: the panel and the window read the
    /// files again as they open, so they say what is saved now.
    @Test func showsWhatTheCommandLineChangedOnceThePanelOrWindowOpens() async throws {
        try await commandLine.turnOn(for: Self.asus, sizes: Self.sizes, switchTo: nil)
        model.refresh()
        var display = try asus()
        #expect(sharp.headerBadge(for: display) == "Sharp Scaling saved")
        #expect(sharp.offer(for: display) == nil)
        #expect(sharp.plan(for: display) == nil)

        try await commandLine.turnOff(for: OverrideKey(display: Self.asus))
        model.refresh()
        display = try asus()
        #expect(sharp.headerBadge(for: display) == nil)
        #expect(sharp.offer(for: display) != nil)
    }

    /// The command line saved the same sizes a moment before Add 5 Sizes…, without a switch.
    /// The switch chosen in the sheet is saved all the same, rather than dropped with a
    /// sheet that closes as if it had been.
    @Test func savesTheSwitchChosenInTheSheetWhenTheSizesAreSavedAlready() async throws {
        let display = try asus()
        try await commandLine.turnOn(for: Self.asus, sizes: Self.sizes, switchTo: nil)
        #expect(await sharp.turnOn(for: display, sizes: Self.sizes, switchTo: Self.native))
        #expect(errors.titles.isEmpty)
        let installed = try #require(try OverrideStore(locations: .staged(at: root)).installedOverride(for: OverrideKey(display: Self.asus)))
        let record = try #require(try SharpScalingRecord(in: installed))
        #expect(record.switchTo == Self.native)
        #expect(record.switchFrom == SharpScalingRecord.SwitchOrigin(Self.asus))
        // And made once the display is back.
        reconnect(offering: Self.sizes)
        let back = try asus()
        #expect(sharp.isSharp(back))
    }

    /// Remove Override… in the window takes Sharp Scaling out with the file, and the page
    /// says so at once.
    @Test func followsTheWindowsEditorsWhenTheyWriteTheFile() async throws {
        try stageSetup()
        let locations = OverrideLocations.staged(at: root)
        let editors = DisplayEditors(
            model: model, store: OverrideStore(locations: locations),
            installer: OverrideInstaller(locations: locations, runner: ShellCommandRunner()), icons: DisplayEditorsTests.everyIcon
        )
        let editor = editors.editor(for: OverrideKey(display: Self.asus))
        let before = try asus()
        #expect(sharp.headerBadge(for: before) == "Sharp Scaling saved")
        await editor.removeOverride()
        #expect(!FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false)))
        let after = try asus()
        #expect(sharp.headerBadge(for: after) == nil)
        #expect(sharp.plan(for: after) != nil)
    }

    @Test func undoSetupPutsBackTheFileFromBefore() async throws {
        _ = await sharp.turnOn(for: try asus(), sizes: Self.sizes, switchTo: nil)
        #expect(FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false)))
        let removed = await sharp.turnOff(for: try asus())
        #expect(removed)
        // There was no file before Sharp Scaling.
        #expect(!FileManager.default.fileExists(atPath: installedFile.path(percentEncoded: false)))
        guard case .off? = sharp.stage(for: try asus()) else {
            Issue.record("expected off")
            return
        }
        // The sizes were never in use, so there is nothing to wait for.
        #expect(sharp.banner(for: try asus()) == nil)
    }

    @Test func removingSizesInUseSaysTheyLastUntilTheReconnect() async throws {
        try stageSetup()
        reconnect(offering: Self.sizes)
        #expect(await sharp.turnOff(for: try asus()))
        #expect(sharp.banner(for: try asus())?.text.title == "Sharp Scaling is removed")
        #expect(sharp.offer(for: try asus()) == nil)
        reconnect(offering: [])
        #expect(sharp.banner(for: try asus()) == nil)
        #expect(sharp.offer(for: try asus()) != nil)
    }

    @Test func removeSkippedSizeKeepsTheSizesMacOSOffers() async throws {
        try stageSetup()
        reconnect(offering: Array(Self.sizes.dropLast()))
        #expect(await sharp.removeSkippedSizes(on: try asus()))
        guard case .ready(let status)? = sharp.stage(for: try asus()) else {
            Issue.record("expected ready")
            return
        }
        #expect(status.saved == Array(Self.sizes.dropLast()))
    }

    @Test func aCancelledPasswordPromptIsNoError() async throws {
        sharp.installer = OverrideInstaller(locations: .staged(at: root), runner: FailingRunner(error: .cancelled))
        sharp.setupRequest = Self.asus.id
        let written = await sharp.turnOn(for: try asus(), sizes: Self.sizes, switchTo: nil)
        #expect(!written)
        #expect(errors.titles.isEmpty)
        // The sheet stays up to try again.
        #expect(sharp.setupRequest == Self.asus.id)
        #expect(sharp.plan(for: try asus()) != nil)
    }

    @Test(arguments: [ResoluteError.overrideChanged(path: "x"), .overridesBusy, .commandFailed(status: 1, message: "no")])
    func showsWhyTheSizesWereNotWritten(error: ResoluteError) async throws {
        sharp.installer = OverrideInstaller(locations: .staged(at: root), runner: FailingRunner(error: error))
        #expect(await !sharp.turnOn(for: try asus(), sizes: Self.sizes, switchTo: nil))
        #expect(errors.titles == ["Sharp Scaling could not be set up"])
        #expect(sharp.working == nil)
    }
}
