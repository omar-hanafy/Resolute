import AppKit
import Observation
import os
import ResoluteKit

/// Answers `resolute`'s requests to keep a hidden mode (Figma 28:82): listens on the agent
/// channel and shows the Keep/Revert dialog, naming who asked, on the display being tried.
///
/// The command has already switched and puts the previous mode back itself unless a person
/// keeps the new one, and it writes History, so the app only asks. One request is up at a
/// time, never while the app's own trial question is; while a command's trial is under way
/// the app model starts no trial of its own (it checks `isCommandOnTrial`). A command learns
/// that at `hello`, before it switches: while a question is up, another command's trial is
/// still ending, or the app is switching a display itself, it is told the app is busy and
/// changes nothing.
@MainActor
@Observable
final class AgentRequests {
    /// Why a request was turned down, in the words the command reports.
    enum Refusal {
        static let busy = "Resolute is already asking about another display setting"
        static let appTrial = "Resolute is already asking about a display setting chosen in the app"
        /// What `hello` hears while the app's own question is up, and while the app switches
        /// a display, which is when that question may be about to come up.
        static let appTrialNow = "\(appTrial). Try again once that is answered."
        static let switching = "Resolute is changing a display setting right now. Try again in a moment."
        static let withdrawn = "the request was withdrawn"
        static let quitting = "Resolute is quitting"
        /// Settings › Command Line & Agents › Hidden modes asked for from the command line is
        /// Don't Allow: `hello` turns the command away, so nothing changes, and a request
        /// that comes anyway is answered Revert.
        static let notAllowed = "Resolute’s Settings don’t allow hidden modes asked for from the command line."
    }

    /// The request whose dialog is up; nil while none is.
    private(set) var current: ConfirmHiddenModeRequest?
    var isAsking: Bool { current != nil }
    /// Whether a command's hidden-mode trial is under way: its question is up, or it heard
    /// `ready` and is switching, or it has its answer and is still putting the previous mode
    /// back. A trial of the app's own started now would take that command's mode for the
    /// one to go back to.
    var isCommandOnTrial: Bool { isAsking || server?.isHeldByCommand == true }

    @ObservationIgnored private let socket: URL
    /// How long a command may hold its connection; tests on a slow machine give more.
    @ObservationIgnored private let limits: AgentChannelServer.Limits
    @ObservationIgnored private let trialSeconds: @MainActor () -> Int
    @ObservationIgnored private let allowsHiddenModes: @MainActor () -> Bool
    @ObservationIgnored private let isAppTrialUp: @MainActor () -> Bool
    @ObservationIgnored private let isAppSwitching: @MainActor () -> Bool
    @ObservationIgnored private let present: @MainActor (TrialDialogModel) -> @MainActor () -> Void
    @ObservationIgnored private let showOutcome: @MainActor (TrialOutcome, TrialQuestion) -> Void
    @ObservationIgnored private let restore: @MainActor (ConfirmHiddenModeRequest, @escaping @MainActor () -> Void) -> Void
    @ObservationIgnored private let clock: @MainActor () -> @MainActor () -> Date
    @ObservationIgnored private var server: AgentChannelServer?
    /// The trial length as the server's queue reads it for `hello`, kept up to date from
    /// `trialSeconds` on the main thread.
    @ObservationIgnored private let advertisedTrialSeconds = OSAllocatedUnfairLock(initialState: AgentChannel.defaultTrialSeconds)
    /// Whether the person allows hidden modes from the command line, as the server's queue
    /// reads it for `hello`, kept up to date from `allowsHiddenModes` on the main thread.
    @ObservationIgnored private let advertisedAllowance = OSAllocatedUnfairLock(initialState: true)
    /// Why the app can't ask right now for a reason of its own, as the server's queue reads
    /// it for `hello`: its own question is up, or it is switching a display. Kept up to date
    /// on the main thread, at once when a switch starts or ends (`appSwitchingChanged()`).
    @ObservationIgnored private let advertisedBusy = OSAllocatedUnfairLock<String?>(initialState: nil)
    /// How many commands went away with a mode on trial that the app has yet to put back, as
    /// the server's queue counts them for `hello`: a command that starts before then would
    /// take the mode on trial for the one to go back to.
    @ObservationIgnored private let restoresToCome = OSAllocatedUnfairLock(initialState: 0)
    @ObservationIgnored private var trialLengthObservation: ObservationLoop?
    /// What closes the dialog that is up for `current`.
    @ObservationIgnored private var closeDialog: (@MainActor () -> Void)?
    /// The last request a person kept, so a command that vanishes right after is not undone;
    /// nil again once the same request comes again.
    @ObservationIgnored private var lastKept: ConfirmHiddenModeRequest?

    private static let log = Logger(subsystem: ResoluteLog.subsystem, category: "agents")

    /// - Parameters:
    ///   - trialSeconds: the app's trial length, which `hello` tells the command; read again
    ///     when what it reads changes.
    ///   - allowsHiddenModes: whether the person allows hidden modes from the command line;
    ///     when not, `hello` turns the command away before it changes anything.
    ///   - isAppTrialUp: whether the app's own Keep/Revert question is up.
    ///   - isAppSwitching: whether the app is switching a display, with or without a trial.
    ///   - present: shows a dialog and returns what closes it (`TrialDialog.present`).
    ///   - showOutcome: the notice after a person answered (`TrialNotice.show`).
    ///   - restore: puts the previous mode back after a command vanished without a word, and
    ///     calls what it is given once it has, or has found it can't.
    ///   - clock: makes the countdown's clock for each request.
    init(
        socket: URL,
        trialSeconds: @escaping @MainActor () -> Int,
        allowsHiddenModes: @escaping @MainActor () -> Bool = { true },
        isAppTrialUp: @escaping @MainActor () -> Bool,
        isAppSwitching: @escaping @MainActor () -> Bool = { false },
        present: @escaping @MainActor (TrialDialogModel) -> @MainActor () -> Void = { TrialDialog.present($0) },
        showOutcome: @escaping @MainActor (TrialOutcome, TrialQuestion) -> Void = { TrialNotice.show($0, $1) },
        restore: @escaping @MainActor (ConfirmHiddenModeRequest, @escaping @MainActor () -> Void) -> Void = { _, done in done() },
        clock: @escaping @MainActor () -> @MainActor () -> Date = { TrialClock.monotonic() },
        limits: AgentChannelServer.Limits = AgentChannelServer.Limits()
    ) {
        self.socket = socket
        self.trialSeconds = trialSeconds
        self.allowsHiddenModes = allowsHiddenModes
        self.isAppTrialUp = isAppTrialUp
        self.isAppSwitching = isAppSwitching
        self.present = present
        self.showOutcome = showOutcome
        self.restore = restore
        self.clock = clock
        self.limits = limits
    }

    /// The app's requests, at the model's socket, with its trial length.
    convenience init(model: AppModel) {
        self.init(
            socket: model.support.agentSocket,
            trialSeconds: { Int(model.preferences.trialLength.duration) },
            allowsHiddenModes: { model.preferences.commandLineHiddenModes == .ask },
            isAppTrialUp: { model.trial.question != nil },
            isAppSwitching: { model.modeChanges.isChangingMode },
            restore: { [weak model] request, done in
                guard let model else { return done() }
                AgentRequests.restorePreviousMode(of: request, in: model, then: done)
            }
        )
        model.modeChanges.onSwitchingChanged = { [weak self] in self?.appSwitchingChanged() }
    }

    // MARK: Listening

    var isListening: Bool { server != nil }

    /// Starts listening at the socket. Another Resolute already listening, or a socket
    /// folder that is not safe, is logged and leaves the channel off: the command then asks
    /// in the terminal.
    func start() {
        guard server == nil else { return }
        let lock = advertisedTrialSeconds
        let allowance = advertisedAllowance
        let busy = advertisedBusy
        let restores = restoresToCome
        trialLengthObservation = ObservationLoop { [weak self] in
            guard let self else { return }
            let seconds = trialSeconds()
            let allows = allowsHiddenModes()
            lock.withLock { $0 = seconds }
            allowance.withLock { $0 = allows }
            appSwitchingChanged()
        }
        let server = AgentChannelServer(
            socket: socket,
            trialSeconds: { lock.withLock { $0 } },
            refusal: { allowance.withLock { $0 } ? nil : Refusal.notAllowed },
            busy: { restores.withLock { $0 } > 0 ? AgentChannel.Busy.finishing : busy.withLock { $0 } },
            limits: limits,
            handler: { [weak self] request in
                let arrived = ContinuousClock.now
                guard let self else { return .reverted(because: Refusal.quitting) }
                // Not a hop to the main actor: see `answer`.
                return await self.answer(request, arrived: arrived)
            },
            abandoned: { [weak self] request, why in
                guard let self else { return }
                // A command that went away leaves its mode for the app to put back. It is
                // counted here, on the server's queue, so the next `hello` already hears
                // busy, until the app has put the mode back.
                let leavesARestore = why == .disconnected
                if leavesARestore { restores.withLock { $0 += 1 } }
                // The main thread may be in a modal session.
                MainRunLoop.perform {
                    self.abandoned(request, why) {
                        if leavesARestore { restores.withLock { $0 -= 1 } }
                    }
                }
            }
        )
        do {
            try server.start()
            self.server = server
        } catch {
            Self.log.error("Could not listen for requests from resolute: \(error.localizedDescription, privacy: .public)")
            trialLengthObservation?.cancel()
            trialLengthObservation = nil
        }
    }

    /// Takes up, for `hello`, whether the app's own question is up or the app is switching.
    /// The observation above follows both, but only at the main run loop's next turn, and a
    /// switch holds the main thread until its question is up: the mode change coordinator
    /// calls this as a switch starts and ends, so a command that says hello meanwhile is
    /// already told the app is busy.
    func appSwitchingChanged() {
        let reason: String? = isAppTrialUp() ? Refusal.appTrialNow : isAppSwitching() ? Refusal.switching : nil
        advertisedBusy.withLock { $0 = reason }
    }

    /// Stops listening. A request under way is dropped and its dialog closes; its command
    /// sees the connection close and puts the previous mode back.
    func stop() {
        trialLengthObservation?.cancel()
        trialLengthObservation = nil
        server?.stop()
        server = nil
    }

    // MARK: Answering

    /// Shows the dialog for `request` and waits for its answer: Keep only from a person
    /// before the countdown ends. Turned down while another question is up, and when the
    /// person doesn't allow hidden modes from the command line, which `hello` checked before
    /// the command switched. Cancelling the task (the command dismissed the request or went
    /// away) closes the dialog.
    ///
    /// The countdown starts when the request `arrived`: the main thread may have been busy,
    /// in the app's own trial for one, and the command's wait started then.
    ///
    /// Nothing here waits for the main actor's turn. The dialog goes up, and its answer comes
    /// back, in the main run loop's own blocks, which also run while an alert is up; work
    /// queued on the main actor waits for an alert that main-actor work opened, and a Keep
    /// clicked meanwhile would reach its command only after the command gave up and put the
    /// previous mode back.
    nonisolated func answer(_ request: ConfirmHiddenModeRequest, arrived: ContinuousClock.Instant? = nil) async -> ConfirmHiddenModeResponse {
        let withdrawal = Withdrawal()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<ConfirmHiddenModeResponse, Never>) in
                MainRunLoop.perform {
                    self.ask(request, arrived: arrived, withdrawal: withdrawal) { continuation.resume(returning: $0) }
                }
            }
        } onCancel: {
            MainRunLoop.perform { withdrawal.withdraw() }
        }
    }

    /// Whether a request was withdrawn, and what closes its dialog once that is up. Only the
    /// main run loop's blocks touch it, in the order they were queued, but a task cancelled
    /// before it started queues its withdrawal first.
    @MainActor
    private final class Withdrawal {
        private(set) var isWithdrawn: Bool
        var dismiss: (@MainActor () -> Void)?

        nonisolated init() {
            isWithdrawn = false
            dismiss = nil
        }

        func withdraw() {
            isWithdrawn = true
            dismiss?()
            dismiss = nil
        }
    }

    /// Asks about `request` and tells `reply` how it ended, once: at once when the request is
    /// turned down, else from the dialog as the person answers or the countdown ends.
    private func ask(
        _ request: ConfirmHiddenModeRequest, arrived: ContinuousClock.Instant?, withdrawal: Withdrawal,
        reply: @escaping @MainActor @Sendable (ConfirmHiddenModeResponse) -> Void
    ) {
        // The same request again means the display was put back since: that Keep is over,
        // also when this one is turned away and its command is killed before it hears so.
        // Another request leaves it, since the Keep may still be on its way to its command.
        if lastKept == request { lastKept = nil }
        guard allowsHiddenModes() else { return reply(.reverted(because: Refusal.notAllowed)) }
        guard current == nil else { return reply(.reverted(because: Refusal.busy)) }
        guard !isAppTrialUp() else { return reply(.reverted(because: Refusal.appTrial)) }
        guard !withdrawal.isWithdrawn else { return reply(.reverted(because: Refusal.withdrawn)) }
        current = request
        let clock = clock()
        let waited = arrived.map { $0.duration(to: .now).components } ?? (seconds: 0, attoseconds: 0)
        let start = clock().addingTimeInterval(-(Double(waited.seconds) + Double(waited.attoseconds) / 1e18))
        let question = Self.question(for: request, at: start)
        let model = TrialDialogModel(question: question, total: TimeInterval(request.trialSeconds), clock: clock)
        model.onAnswer = { [weak self] answer in
            withdrawal.dismiss = nil
            guard let self else { return reply(.reverted(because: Refusal.quitting)) }
            // Noted as the person clicks, before the command hears: one killed meanwhile
            // must not have the mode put back.
            if answer == .kept { lastKept = request }
            closeDialog?()
            closeDialog = nil
            current = nil
            switch answer {
            case .kept:
                showOutcome(.kept, question)
                reply(.keptByPerson)
            case .reverted:
                showOutcome(.switchedBack, question)
                reply(.revertedByPerson)
            case .noAnswer:
                reply(.noAnswer(after: request.trialSeconds))
            case .dismissed:
                reply(.reverted(because: Refusal.withdrawn))
            }
        }
        let close = present(model)
        // An answer given while the dialog went up had nothing to close yet.
        if model.answer == nil {
            closeDialog = close
            withdrawal.dismiss = { model.dismiss() }
        } else {
            close()
        }
    }

    /// The question the dialog asks for `request`, counting down from `start`.
    static func question(for request: ConfirmHiddenModeRequest, at start: Date) -> TrialQuestion {
        TrialQuestion(
            displayID: request.display.id, displayName: request.display.name, mode: request.mode,
            previousMode: request.previousMode,
            countdown: RevertCountdown(start: start, duration: TimeInterval(request.trialSeconds)),
            requester: request.requester
        )
    }

    /// A command that was killed or crashed puts nothing back, so the app does, unless a
    /// person kept the mode. A command that said it stopped waiting puts it back itself.
    /// `done` runs once nothing more is to come: at once, or when the mode is back.
    func abandoned(
        _ request: ConfirmHiddenModeRequest, _ why: AgentChannel.Abandonment, then done: @escaping @MainActor () -> Void = {}
    ) {
        guard why == .disconnected, lastKept != request else { return done() }
        Self.log.notice("The command asking about \(request.display.name, privacy: .public) went away; putting the previous mode back")
        restore(request, done)
    }

    /// Puts `request`'s previous mode back on its display as the command's own revert would:
    /// for the session only (the one before may itself have been kept only until logout),
    /// else the display's default mode, never the mode on trial. A display that shows another
    /// mode was changed since and is left alone; one that is away, maybe because it can't
    /// show the mode on trial, is waited for as the app's own trials are. A switch under way
    /// goes first, since its countdown turns other changes away.
    ///
    /// The command can't record how its trial ended any more, so History says it here.
    ///
    /// `done` runs once the switch back was made, was left to wait for the display, or
    /// turned out not to be possible.
    static func restorePreviousMode(
        of request: ConfirmHiddenModeRequest, in model: AppModel, then done: @escaping @MainActor () -> Void = {}
    ) {
        model.modeChanges.afterSwitch { [weak model] in
            defer { done() }
            guard let model else { return }
            model.refresh()
            let reference = request.display
            func isOnTrial(_ display: Display) -> Bool {
                display.id == reference.id && display.vendorID == reference.vendorID
                    && display.productID == reference.productID && display.serialNumber == reference.serialNumber
            }
            // Another display may have the ID of the one on trial, which is away: its revert
            // then waits for it under the ID it had, as a trial's does.
            guard let display = model.displays.first(where: isOnTrial) ?? model.lastSeenDisplays.last(where: isOnTrial),
                  let trialMode = display.modes.first(where: { $0.modeID == request.modeID }),
                  let restore = ModeSwitcher.restore(undoing: request.modeID, on: display, backTo: request.previousModeID)
            else {
                Self.log.error("Could not put the previous mode back on \(reference.name, privacy: .public): its modes are not known")
                return
            }
            var before = display
            before.currentModeID = request.previousModeID
            let history = model.history(from: request.requester.source)
            let progress: ModeSwitcher.RestoreProgress?
            do {
                progress = try model.modeChanges.putBack(restore)
            } catch {
                history.recordSwitch(of: before, to: trialMode, outcome: .failed(message: error.localizedDescription))
                model.refresh()
                return
            }
            switch progress {
            case .restored?:
                history.recordSwitch(of: before, to: trialMode, outcome: .reverted(.unspecified))
            case .leftAlone?:
                history.recordSwitch(of: before, to: trialMode, outcome: .reverted(.displayChanged))
            case .waiting?:
                model.recordWhenRevertEnds(switching: before, to: trialMode, from: request.requester.source)
            case nil:
                return
            }
            model.refresh()
        }
    }
}
