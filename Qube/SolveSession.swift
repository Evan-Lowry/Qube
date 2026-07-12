//
//  SolveSession.swift
//  Qube
//
//  Local model follows decoded turns and only accepts an automatic facelets
//  repair when the hardware serial counter proves that moves were missed.
//

import Combine
import Foundation
import SwiftUI

@MainActor
final class SolveSession: ObservableObject {
    enum Phase: Equatable {
        case waitingForCube
        case solveCubeFirst
        case scrambling
        case ready
        case solving
        case finished
    }

    @Published private(set) var phase: Phase = .waitingForCube
    @Published private(set) var scramble: [String] = []
    @Published private(set) var scrambleProgress: Int = 0
    @Published private(set) var expandedScramble: [String] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var finishTime: TimeInterval?
    @Published private(set) var solveMoveCount: Int = 0
    /// Notation tokens recorded during the current/last smart-cube solve.
    @Published private(set) var solutionMoves: [String] = []
    @Published private(set) var hint: String = "Connect your cube to begin."
    @Published private(set) var lastUserMove: String = ""
    @Published private(set) var isOffScramble: Bool = false
    @Published private(set) var isSolved: Bool = true
    @Published private(set) var liveCube: Cube333 = .solved
    @Published private(set) var stateSource: String = "none"
    @Published private(set) var isResyncing = false
    /// Remaining inspection seconds while in ready; `nil` when inspection is off or not running.
    @Published private(set) var inspectionRemaining: TimeInterval?
    /// True while a post-scramble inspection countdown is active.
    @Published private(set) var isInspecting = false
    /// True when the UI should show green “ready to start” (inspection finished, or no inspection).
    @Published private(set) var isStartReady = false

    var scrambleLength = 20
    /// When false, Qube is a normal touch timer — no BLE required.
    var usesSmartCube = true
    /// False-start / mis-stop protection: discard solves shorter than this (0 = off).
    var minSolveDuration: TimeInterval = 0.5
    /// Inspection length after scramble completes; `0` disables.
    var inspectionDuration: TimeInterval = 0

    var onRequestHardwareState: (() -> Void)?
    var onResetMoveStream: (() -> Void)?
    var onPrepareHardwareResync: (() -> Void)?
    var onAcceptHardwareSerial: ((Int) -> Void)?
    var onCalibrateHardwareAsSolved: (() -> Void)?
    /// duration, moveCount, scramble, solutionMoves
    var onSolveFinished: ((TimeInterval, Int, [String], [String]) -> Void)?
    /// Fired once each for 8s and 12s remaining during a 15s-style inspection (when those thresholds apply).
    var onInspectionCue: ((Int) -> Void)?

    @Published private(set) var canUsePreviousScramble = false

    private var startedAt: Date?
    private var startedAtCubeTimestamp: TimeInterval?
    private var lastAppliedSerial: Int?
    private var scrambleCheckpoints: [Cube333] = [.solved]
    private var targetState: Cube333 = .solved
    private var hasModel = false
    private var ticker: AnyCancellable?
    private var inspectionTicker: AnyCancellable?
    private var inspectionEndsAt: Date?
    private var inspectionCue8Fired = false
    private var inspectionCue12Fired = false
    private var isTransitioning = false
    private var forceNextFacelets = false
    private var awaitingAutomaticResync = false
    /// A `F2`-style token may be completed as either two clockwise or two
    /// counter-clockwise quarter turns. This tracks the latter halfway state.
    private var alternateDoubleTurnProgress: Int?
    /// Stack of prior scrambles (most recent last), capped at 10.
    private var previousScrambles: [[String]] = []
    private let maxPreviousScrambles = 10

    private func trace(_ message: @autoclosure () -> String) {
        #if DEBUG
        print("[QubeSession] \(message())")
        #endif
    }

    var scrambleFraction: Double {
        let total = max(scrambleCheckpoints.count - 1, 1)
        return Double(scrambleProgress) / Double(total)
    }

    var nextScrambleToken: String? {
        guard phase == .scrambling else { return nil }
        guard scrambleProgress < expandedScramble.count else { return nil }
        if alternateDoubleTurnProgress == scrambleProgress,
           let inverse = Cube333.inverse(expandedScramble[scrambleProgress]) {
            return inverse
        }
        return expandedScramble[scrambleProgress]
    }

    // MARK: - Connection / mode

    /// Switch between smart-cube and normal (touch) timer mode.
    func setUsesSmartCube(_ enabled: Bool) {
        // Even when the flag is already correct, fix a stuck “waiting for cube” UI
        // (e.g. cold launch with smart cube off).
        if usesSmartCube == enabled {
            if !enabled, phase == .waitingForCube || phase == .solveCubeFirst {
                enterManualMode()
            }
            return
        }
        usesSmartCube = enabled
        if enabled {
            resetToWaiting()
            hint = "Connect your cube to begin."
        } else {
            enterManualMode()
        }
    }

    /// Drop BLE-driven phases and start a normal scramble/timer flow.
    private func enterManualMode() {
        forceNextFacelets = false
        awaitingAutomaticResync = false
        isResyncing = false
        stopTicker()
        clearInspection()
        startScramblePhase()
    }

    func cubeConnectionChanged(connected: Bool, streamLive: Bool) {
        guard usesSmartCube else { return }
        if !connected {
            resetToWaiting()
            return
        }
        if phase == .waitingForCube {
            phase = .solveCubeFirst
            setModel(.solved, source: "connect")
            hint = "Solve the cube, then you’ll get a scramble."
        }
    }

    // MARK: - Hardware facelets

    /// Hardware snapshots are the confirmed state. Their serial counter makes
    /// it safe to ignore stale replies and to suppress duplicate MOVE packets.
    func updateStateFromCube(_ snapshot: CubeSnapshot) {
        guard usesSmartCube else { return }

        let state = snapshot.state
        let forced = forceNextFacelets
        let recoveringGap = awaitingAutomaticResync

        guard state.isValidCubieState else {
            if forced || recoveringGap {
                hint = "Got invalid cube data — trying again."
                onRequestHardwareState?()
            }
            return
        }

        if forced {
            forceNextFacelets = false
            isResyncing = false
        }

        guard forced || recoveringGap || shouldAcceptSnapshot(serial: snapshot.serial) else {
            trace("ignored stale snapshot serial=\(snapshot.serial) last=\(lastAppliedSerial.map(String.init) ?? "-")")
            return
        }

        awaitingAutomaticResync = false
        lastAppliedSerial = snapshot.serial
        onAcceptHardwareSerial?(snapshot.serial)
        setModel(state, source: forced ? "facelets-resync" : "facelets-confirmed")
        trace("accepted snapshot serial=\(snapshot.serial) solved=\(state.isSolved) phase=\(phase)")

        switch phase {
        case .waitingForCube:
            return

        case .solveCubeFirst:
            if state.isSolved {
                hint = "Hardware reports solved — ready to scramble."
            } else {
                hint = "Solve the physical cube, then start a scramble."
            }

        case .scrambling:
            recomputeScrambleProgress()

        case .ready:
            if state.faceletsString != targetState.faceletsString {
                beginSolve(
                    initialMoveCount: 1,
                    startedAt: snapshot.receivedAt,
                    cubeTimestamp: nil
                )
            }

        case .solving:
            if state.isSolved {
                finishSolve(at: snapshot.receivedAt, cubeTimestamp: nil)
            } else {
                hint = forced ? "Resynced from cube." : "Hardware state confirmed."
            }

        case .finished:
            break
        }
    }

    // MARK: - Move stream

    /// Apply serial-ordered turns immediately, then let the debounced hardware
    /// snapshot confirm or correct the result.
    func handleMoves(_ moves: [CubeMove], serialGap: Int = 1, needsResync: Bool = false) {
        guard usesSmartCube else { return }

        if needsResync {
            awaitingAutomaticResync = true
            let missedCount = max(serialGap, 1)

            if phase == .ready {
                beginSolve(
                    initialMoveCount: missedCount,
                    startedAt: Date(),
                    cubeTimestamp: nil,
                    firstMoves: []
                )
            } else if phase == .solving {
                solveMoveCount += missedCount
            }

            hint = "Catching up with the cube…"
            return
        }

        guard !moves.isEmpty else { return }

        if !hasModel {
            setModel(.solved, source: "assumed-solved")
        }

        for move in moves {
            guard phase != .finished else { break }

            lastAppliedSerial = move.serial
            lastUserMove = move.notation
            var next = liveCube
            next.apply(move.notation)
            setModel(next, source: moves.count > 1 ? "moves-burst" : "moves")
            trace("applied \(move.notation)#\(move.serial) cubeTime=\(move.cubeTimestamp ?? -1) solved=\(liveCube.isSolved) phase=\(phase)")

            switch phase {
            case .solveCubeFirst:
                hint = liveCube.isSolved
                    ? "Model solved — tap scramble when ready."
                    : "Confirm when the physical cube is solved."

            case .scrambling:
                recomputeScrambleProgress()

            case .ready:
                beginSolve(
                    initialMoveCount: 1,
                    startedAt: move.date,
                    cubeTimestamp: move.cubeTimestamp,
                    firstMoves: [move.notation]
                )

            case .solving:
                solveMoveCount += 1
                solutionMoves.append(move.notation)
                if liveCube.isSolved {
                    finishSolve(at: move.date, cubeTimestamp: move.cubeTimestamp)
                }

            default:
                break
            }
        }
    }

    func handleMove(_ notation: String) {
        handleMoves([CubeMove(notation: notation, serial: 0, date: Date())])
    }

    func tick(now: Date = Date()) {
        guard phase == .solving, let startedAt else { return }
        elapsed = now.timeIntervalSince(startedAt)
    }

    // MARK: - User actions

    func newScramble() {
        guard phase != .solving else { return }
        if usesSmartCube {
            guard phase != .waitingForCube else { return }
        }
        startScramblePhase()
    }

    /// Pop the previous scramble (if any) and re-enter scramble phase with it.
    func usePreviousScramble() {
        guard phase != .solving else { return }
        guard let previous = previousScrambles.popLast() else { return }
        canUsePreviousScramble = !previousScrambles.isEmpty
        applyScrambleSequence(previous, rememberCurrent: false)
    }

    /// Re-enter scramble phase with the same tokens (progress reset).
    func repeatCurrentScramble() {
        guard phase != .solving else { return }
        guard !scramble.isEmpty else { return }
        applyScrambleSequence(scramble, rememberCurrent: false)
    }

    func markScrambleDone() {
        guard phase == .scrambling else { return }
        setModel(targetState, source: "manual-scramble-done")
        if usesSmartCube {
            onResetMoveStream?()
        }
        enterReady()
    }

    func confirmSolvedForScramble() {
        guard phase == .solveCubeFirst || phase == .waitingForCube else { return }
        setModel(.solved, source: "user-confirm")
        if usesSmartCube {
            onResetMoveStream?()
        }
        startScramblePhase()
    }

    /// Manual mode: tap while ready starts the timer without a cube turn.
    func startSolveManually() {
        guard !usesSmartCube, phase == .ready else { return }
        beginSolve(initialMoveCount: 0, startedAt: Date(), cubeTimestamp: nil)
    }

    /// Manual mode: tap while solving stops the timer.
    func stopSolveManually() {
        guard !usesSmartCube, phase == .solving else { return }
        finishSolve(at: Date(), cubeTimestamp: nil)
    }

    func dismissFinishAndNext() {
        guard phase == .finished else { return }
        setModel(.solved, source: "post-solve")
        onResetMoveStream?()
        startScramblePhase()
    }

    func markSolvedNow() {
        guard phase == .solving else { return }
        setModel(.solved, source: "user-solved")
        onResetMoveStream?()
        finishSolve()
    }

    func resetModelToSolved() {
        setModel(.solved, source: "user-reset")
        onResetMoveStream?()
        if phase == .scrambling {
            scrambleProgress = 0
            isOffScramble = false
            updateScrambleHint()
            hint = "Model reset to solved. Apply the scramble again."
        } else if phase == .solving {
            hint = "Model reset to solved (timer still running)."
        } else {
            hint = "Model reset to solved."
        }
    }

    /// Align both models, not just the on-screen cube. The physical cube must
    /// already be solved; otherwise this intentionally makes its internal state
    /// disagree with the stickers.
    func calibrateCubeAsSolved() {
        forceNextFacelets = true
        awaitingAutomaticResync = false
        isResyncing = true
        setModel(.solved, source: "calibrating-solved")
        phase = .solveCubeFirst
        elapsed = 0
        finishTime = nil
        solveMoveCount = 0
        solutionMoves = []
        startedAt = nil
        startedAtCubeTimestamp = nil
        stopTicker()
        hint = "Calibrating the cube as solved…"
        onCalibrateHardwareAsSolved?()
    }

    func resyncFromCube() {
        forceNextFacelets = true
        awaitingAutomaticResync = false
        isResyncing = true
        hint = "Reading cube state…"
        onPrepareHardwareResync?()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if isResyncing {
                isResyncing = false
                forceNextFacelets = false
                hint = "Resync timed out — try again or Reset model."
            }
        }
    }

    // MARK: - Internals

    private func setModel(_ state: Cube333, source: String) {
        liveCube = state
        hasModel = true
        isSolved = state.isSolved
        stateSource = source
    }

    private func shouldAcceptSnapshot(serial: Int) -> Bool {
        guard let lastAppliedSerial else { return true }
        let distance = (serial - lastAppliedSerial) & 0xFF
        // Equal is the normal confirmation case. Values in the forward half of
        // the serial ring are newer; the other half are delayed stale replies.
        return distance == 0 || distance < 128
    }

    private func resetToWaiting() {
        isTransitioning = false
        forceNextFacelets = false
        awaitingAutomaticResync = false
        isResyncing = false
        alternateDoubleTurnProgress = nil
        phase = .waitingForCube
        scramble = []
        expandedScramble = []
        scrambleCheckpoints = [.solved]
        scrambleProgress = 0
        elapsed = 0
        finishTime = nil
        solveMoveCount = 0
        solutionMoves = []
        startedAt = nil
        startedAtCubeTimestamp = nil
        lastAppliedSerial = nil
        hasModel = false
        liveCube = .solved
        targetState = .solved
        isOffScramble = false
        isSolved = true
        stateSource = "none"
        lastUserMove = ""
        hint = usesSmartCube ? "Connect your cube to begin." : "Tap to get a scramble."
        stopTicker()
        clearInspection()
    }

    private func startScramblePhase() {
        let scr = Cube333.generateScramble(length: max(scrambleLength, 1))
        applyScrambleSequence(scr, rememberCurrent: true)
    }

    /// Install a scramble sequence, rebuild checkpoints, and enter scrambling.
    /// - Parameter rememberCurrent: when true, push the existing scramble onto the previous stack first.
    private func applyScrambleSequence(_ scr: [String], rememberCurrent: Bool) {
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        if rememberCurrent {
            pushCurrentScrambleToHistory()
        }

        let expanded = Cube333.expandToQuarterTurns(scr)

        let start = Cube333.solved
        var state = start
        var points: [Cube333] = [state]
        for quarter in expanded {
            state.apply(quarter)
            points.append(state)
        }

        scramble = scr
        expandedScramble = expanded
        scrambleCheckpoints = points
        targetState = points.last ?? start
        scrambleProgress = 0
        isOffScramble = false
        elapsed = 0
        finishTime = nil
        solveMoveCount = 0
        // Keep last solution on screen until a new solve starts; clear active path only.
        solutionMoves = []
        startedAt = nil
        startedAtCubeTimestamp = nil
        lastUserMove = ""
        forceNextFacelets = false
        awaitingAutomaticResync = false
        alternateDoubleTurnProgress = nil
        isResyncing = false

        setModel(start, source: "scramble-start")
        phase = .scrambling
        hint = usesSmartCube
            ? "Apply the scramble on your cube."
            : "Scramble with any cube, then tap when ready."
        stopTicker()
        clearInspection()
        // Clear the phase count but keep the hardware serial baseline so the
        // first fast burst can replay every new turn.
        if usesSmartCube {
            onResetMoveStream?()
        }
    }

    private func pushCurrentScrambleToHistory() {
        guard !scramble.isEmpty else { return }
        previousScrambles.append(scramble)
        if previousScrambles.count > maxPreviousScrambles {
            previousScrambles.removeFirst(previousScrambles.count - maxPreviousScrambles)
        }
        canUsePreviousScramble = true
    }

    private func recomputeScrambleProgress() {
        guard phase == .scrambling, !scrambleCheckpoints.isEmpty else { return }
        guard !isTransitioning else { return }

        if liveCube.isSolved {
            scrambleProgress = 0
            isOffScramble = false
            updateScrambleHint()
            return
        }

        let liveFacelets = liveCube.faceletsString
        if liveFacelets == targetState.faceletsString {
            enterReady()
            return
        }

        var best = -1
        for (idx, checkpoint) in scrambleCheckpoints.enumerated() {
            if checkpoint.faceletsString == liveFacelets {
                best = idx
            }
        }

        if best >= 0 {
            alternateDoubleTurnProgress = nil
            isOffScramble = false
            scrambleProgress = best
            if best >= scrambleCheckpoints.count - 1 {
                enterReady()
            } else {
                updateScrambleHint()
            }
        } else if let alternateProgress = alternateDoubleTurnProgress(for: liveCube) {
            scrambleProgress = alternateProgress
            alternateDoubleTurnProgress = alternateProgress
            isOffScramble = false
            updateScrambleHint()
        } else {
            alternateDoubleTurnProgress = nil
            isOffScramble = true
            hint = "Off scramble — use Resync or Reset model"
        }
    }

    private func updateScrambleHint() {
        if scrambleProgress >= expandedScramble.count {
            hint = "Scramble looks complete."
        } else {
            // Current move is highlighted in the scramble chips — no “Next:” text.
            hint = usesSmartCube
                ? "Apply the scramble on your cube."
                : "Scramble with any cube, then tap when ready."
        }
    }

    private func nextDoubleTurnHint() -> String? {
        guard alternateDoubleTurnProgress == nil else { return nil }
        guard scrambleProgress + 1 < expandedScramble.count else { return nil }
        let a = expandedScramble[scrambleProgress]
        let b = expandedScramble[scrambleProgress + 1]
        guard a == b else { return nil }
        if a.hasSuffix("'") { return String(a.prefix(1)) + "2" }
        return a + "2"
    }

    /// `X2` can be done as `X X` (main checkpoints) or `X' X'`.
    /// After the first `X'` we sit between quarters — that state is not on the main
    /// checkpoint list, so we must keep recognizing it until the second half finishes.
    private func alternateDoubleTurnProgress(for state: Cube333) -> Int? {
        var tokenStart = 0
        let facelets = state.faceletsString
        for token in scramble {
            let quarters = Cube333.expandToQuarterTurns([token]).count
            defer { tokenStart += quarters }

            guard token.hasSuffix("2"),
                  quarters == 2,
                  tokenStart < scrambleCheckpoints.count else {
                continue
            }

            // Only while this double-turn is the current / in-progress token.
            // `scrambleProgress == tokenStart`     → about to start X2 (or just arrived)
            // `scrambleProgress == tokenStart + 1` → already on the alternate half
            guard scrambleProgress == tokenStart || scrambleProgress == tokenStart + 1 else {
                continue
            }

            let face = String(token.prefix(1))
            var alternateHalf = scrambleCheckpoints[tokenStart]
            alternateHalf.apply(face + "'")
            if alternateHalf.faceletsString == facelets {
                return tokenStart + 1
            }
        }
        return nil
    }

    private func enterReady() {
        guard phase == .scrambling else { return }
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        scrambleProgress = max(scrambleCheckpoints.count - 1, 0)
        isOffScramble = false
        setModel(targetState, source: "scramble-complete")
        phase = .ready
        elapsed = 0
        startedAt = nil
        startedAtCubeTimestamp = nil
        if usesSmartCube {
            onResetMoveStream?()
        }
        beginInspectionIfNeeded()
    }

    private func beginInspectionIfNeeded() {
        stopInspectionTicker()
        inspectionCue8Fired = false
        inspectionCue12Fired = false

        guard inspectionDuration > 0 else {
            isInspecting = false
            inspectionRemaining = nil
            inspectionEndsAt = nil
            isStartReady = true
            hint = usesSmartCube
                ? "Scramble done. Turn any face to start the timer."
                : "Ready — start when you are."
            return
        }

        isInspecting = true
        isStartReady = false
        inspectionEndsAt = Date().addingTimeInterval(inspectionDuration)
        inspectionRemaining = inspectionDuration
        hint = usesSmartCube
            ? "Inspection — turn any face to start."
            : "Inspection — start when ready."
        startInspectionTicker()
    }

    private func startInspectionTicker() {
        stopInspectionTicker()
        inspectionTicker = Timer.publish(every: 0.01, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] date in
                self?.tickInspection(now: date)
            }
    }

    private func stopInspectionTicker() {
        inspectionTicker?.cancel()
        inspectionTicker = nil
    }

    private func tickInspection(now: Date = Date()) {
        guard phase == .ready, isInspecting, let ends = inspectionEndsAt else { return }
        let remaining = ends.timeIntervalSince(now)

        // Judge-style cues at 12s and 8s remaining (when the window is long enough).
        if inspectionDuration >= 12, !inspectionCue12Fired, remaining <= 12.0 {
            inspectionCue12Fired = true
            onInspectionCue?(12)
        }
        if inspectionDuration >= 8, !inspectionCue8Fired, remaining <= 8.0 {
            inspectionCue8Fired = true
            onInspectionCue?(8)
        }

        if remaining <= 0 {
            inspectionRemaining = 0
            isInspecting = false
            isStartReady = true
            stopInspectionTicker()
            hint = usesSmartCube
                ? "Go — turn any face to start."
                : "Go — start the timer."
            return
        }

        inspectionRemaining = remaining
        isStartReady = false
    }

    private func clearInspection() {
        stopInspectionTicker()
        isInspecting = false
        inspectionRemaining = nil
        inspectionEndsAt = nil
        isStartReady = false
        inspectionCue8Fired = false
        inspectionCue12Fired = false
    }

    private func beginSolve(
        initialMoveCount: Int = 1,
        startedAt: Date = Date(),
        cubeTimestamp: TimeInterval?,
        firstMoves: [String] = []
    ) {
        guard phase == .ready else { return }
        clearInspection()
        phase = .solving
        self.startedAt = startedAt
        startedAtCubeTimestamp = cubeTimestamp
        elapsed = max(0, Date().timeIntervalSince(startedAt))
        solveMoveCount = max(initialMoveCount, 0)
        solutionMoves = firstMoves
        // Keep count consistent with recorded path when we know every turn.
        if !firstMoves.isEmpty {
            solveMoveCount = max(solveMoveCount, firstMoves.count)
        }
        hint = usesSmartCube ? "Solving…" : "Tap to stop."
        startTicker()
        // Smart cube only: model may already look solved from a bad resync.
        if usesSmartCube, liveCube.isSolved {
            finishSolve(at: startedAt, cubeTimestamp: cubeTimestamp)
        }
    }

    private func finishSolve(at date: Date = Date(), cubeTimestamp: TimeInterval? = nil) {
        guard phase == .solving else { return }
        if let startedAtCubeTimestamp, let cubeTimestamp {
            elapsed = max(0, cubeTimestamp - startedAtCubeTimestamp)
        } else if let startedAt {
            elapsed = max(0, date.timeIntervalSince(startedAt))
        }

        // Accidental / mis-stop protection (manual + smart cube).
        if minSolveDuration > 0, elapsed < minSolveDuration {
            abortTinySolve()
            return
        }

        finishTime = elapsed
        phase = .finished
        setModel(.solved, source: "solved")
        hint = "Solved!"
        stopTicker()
        onSolveFinished?(elapsed, solveMoveCount, scramble, solutionMoves)
    }

    /// False-start recovery: return to ready without saving history.
    private func abortTinySolve() {
        stopTicker()
        startedAt = nil
        startedAtCubeTimestamp = nil
        elapsed = 0
        finishTime = nil
        solveMoveCount = 0
        solutionMoves = []
        setModel(targetState, source: "false-start")
        phase = .ready
        hint = usesSmartCube ? "Ignored accidental start" : "Ignored short stop — hold to start again"
        if usesSmartCube {
            onResetMoveStream?()
        }
        // Don't re-run full inspection after a false start — arm go immediately.
        clearInspection()
        isStartReady = true
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.publish(every: 0.01, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] date in
                self?.tick(now: date)
            }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }
}
