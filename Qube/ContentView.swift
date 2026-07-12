//
//  ContentView.swift
//  Qube
//

import Combine
import CoreBluetooth
import SwiftUI

struct ContentView: View {
    @StateObject private var cube = QubeBluetoothManager()
    @StateObject private var session = SolveSession()
    @StateObject private var history = SolveHistory()

    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("showCubeNet") private var showCubeNet = true
    @AppStorage("scrambleLength") private var scrambleLength = 20
    @AppStorage("accentColor") private var accentColorName = "blue"
    @AppStorage("timerFont") private var timerFont = "lcd"
    @AppStorage("showMoveCount") private var showMoveCount = true
    @AppStorage("showTPSBadge") private var showTPSBadge = false
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("keepScreenOn") private var keepScreenOn = true
    @AppStorage("useSmartCube") private var useSmartCube = true
    @AppStorage("hideTimeWhileSolving") private var hideTimeWhileSolving = false
    @AppStorage("showAveragesOnTimer") private var showAveragesOnTimer = true
    @AppStorage("timerPrecision") private var timerPrecision = "centi"
    @AppStorage("holdToStart") private var holdToStart = true
    /// Ignore solves shorter than this many milliseconds (0 = off). Manual + smart cube.
    @AppStorage("ignoreSolvesUnderMs") private var ignoreSolvesUnderMs = 500
    /// Inspection countdown after scramble: 0 = off, else seconds.
    @AppStorage("inspectionSeconds") private var inspectionSeconds = 0
    @State private var showingCalibrationConfirmation = false
    @State private var showingNewSessionSheet = false
    @State private var sessionToEdit: CubingSession?
    @State private var latestPenalty: SolvePenalty = .none
    @State private var isHoldingToStart = false
    @State private var isHoldReady = false
    @State private var holdStartTask: Task<Void, Never>?
    @State private var finishedGestureToast: String?
    /// Soft delete confirm: first ← swipe arms, second ← swipe within the window deletes.
    @State private var deleteArmed = false
    @State private var deleteArmTask: Task<Void, Never>?
    /// So practice can own the move stream without starting timer solves.
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            timerScreen
                .tabItem {
                    Label("Timer", systemImage: "timer")
                }
                .tag(0)

            TimesView(history: history)
                .tabItem {
                    Label("Times", systemImage: "list.bullet")
                }
                .tag(1)

            StatsView(history: history)
                .tabItem {
                    Label("Stats", systemImage: "chart.bar.xaxis")
                }
                .tag(2)

            PracticeView(cube: cube)
                .tabItem {
                    Label("Practice", systemImage: "square.grid.3x3")
                }
                .tag(3)

            SettingsView(cube: cube, history: history)
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .tag(4)
        }
        .tint(AppAccent.color(named: accentColorName))
        .liquidGlassTabBar()
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: cube.connectedCube?.identifier) { _, _ in
            guard useSmartCube else { return }
            session.cubeConnectionChanged(
                connected: cube.connectedCube != nil,
                streamLive: cube.isStreamLive
            )
        }
        .onChange(of: cube.isStreamLive) { _, live in
            guard useSmartCube else { return }
            session.cubeConnectionChanged(
                connected: cube.connectedCube != nil,
                streamLive: live
            )
        }
        .onChange(of: scrambleLength) { _, length in
            session.scrambleLength = length
        }
        .onChange(of: useSmartCube) { _, enabled in
            applySmartCubeSetting(enabled)
        }
        .onChange(of: keepScreenOn) { _, _ in
            updateSolveFeedback(for: session.phase)
        }
        .onChange(of: ignoreSolvesUnderMs) { _, ms in
            session.minSolveDuration = TimeInterval(ms) / 1000
        }
        .onChange(of: inspectionSeconds) { _, seconds in
            session.inspectionDuration = TimeInterval(seconds)
        }
        .onReceive(cube.movesReceived) { batch in
            // Only drive the timer session on the Timer tab (practice drills use the same stream).
            guard useSmartCube, selectedTab == 0 else { return }
            session.handleMoves(batch.moves, serialGap: batch.serialGap, needsResync: batch.needsResync)
        }
        .onReceive(cube.stateReceived) { snapshot in
            guard useSmartCube, selectedTab == 0 else { return }
            session.updateStateFromCube(snapshot)
        }
        .onAppear(perform: configureSession)
        .confirmationDialog(
            "Calibrate cube as solved?",
            isPresented: $showingCalibrationConfirmation,
            titleVisibility: .visible
        ) {
            Button("Calibrate", role: .destructive) {
                session.calibrateCubeAsSolved()
            }
        } message: {
            Text("Only continue if the physical cube is solved. This resets the cube’s internal state as well as the app’s model.")
        }
        .sheet(isPresented: $showingNewSessionSheet) {
            SessionEditorSheet(history: history, mode: .create)
                .presentationDetents([.medium])
        }
        .sheet(item: $sessionToEdit) { session in
            SessionEditorSheet(history: history, mode: .edit(session))
                .presentationDetents([.medium])
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private func configureSession() {
        session.scrambleLength = scrambleLength
        session.minSolveDuration = TimeInterval(ignoreSolvesUnderMs) / 1000
        session.inspectionDuration = TimeInterval(inspectionSeconds)
        session.onRequestHardwareState = cube.requestCubeState
        session.onResetMoveStream = cube.beginMovePhase
        session.onPrepareHardwareResync = cube.resetMoveStream
        session.onAcceptHardwareSerial = cube.syncMoveStream(to:)
        session.onCalibrateHardwareAsSolved = cube.calibrateInternalStateAsSolved
        session.onInspectionCue = { [hapticsEnabled] _ in
            guard hapticsEnabled else { return }
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        }
        session.onSolveFinished = { duration, moves, scramble, solutionMoves in
            history.add(
                duration: duration,
                moveCount: moves,
                scramble: scramble,
                solutionMoves: solutionMoves
            )
        }
        // Use the mode setter so manual starts in scramble (not "Connect your cube").
        // Directly assigning usesSmartCube skips enter-manual and leaves the wrong hint.
        session.setUsesSmartCube(useSmartCube)
    }

    private func applySmartCubeSetting(_ enabled: Bool) {
        session.setUsesSmartCube(enabled)
        if !enabled {
            // Free the radio if the user is going fully manual.
            if cube.connectedCube != nil || cube.isScanning {
                cube.disconnect()
                cube.stopScanning()
            }
        }
    }

    private var timerScreen: some View {
        Group {
            if session.phase == .solving {
                solvingScreen
            } else {
                timerDashboard
            }
        }
        .onChange(of: session.phase) { _, phase in
            if phase != .ready {
                cancelHoldToStart()
            }
            if phase == .finished {
                latestPenalty = .none
                finishedGestureToast = nil
                clearDeleteArm()
            } else {
                clearDeleteArm()
            }
            updateSolveFeedback(for: phase)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            cancelHoldToStart()
        }
    }

    private func updateSolveFeedback(for phase: SolveSession.Phase) {
        UIApplication.shared.isIdleTimerDisabled = keepScreenOn && phase == .solving
        guard hapticsEnabled, phase == .finished else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // Slightly stronger cue for a new personal best.
        if isCurrentSolvePersonalBest {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.9)
        }
    }

    private var isCurrentSolvePersonalBest: Bool {
        guard let current = session.finishTime else { return false }
        guard let best = history.best else { return true }
        return current <= best + 0.000_5
    }

    /// Manual ready + hold-to-start setting (not used for smart cube or other phases).
    private var shouldUseHoldToStart: Bool {
        holdToStart && !useSmartCube && session.phase == .ready
    }

    private var dashboardGestureMode: DashboardPhaseGesture.Mode {
        if session.phase == .finished { return .finishedSwipes }
        if shouldUseHoldToStart { return .holdToStart }
        return .tap
    }

    private var timerDashboard: some View {
        NavigationStack {
            GeometryReader { geo in
                // Map the *device* screen midpoint into this view’s coordinates
                // (content area center is shifted up by the tab bar / nav bar).
                let screenMid = Self.deviceScreenCenter(in: geo)

                ZStack {
                    VStack(spacing: 0) {
                        scrambleBlock
                            .padding(.horizontal, 20)
                            .padding(.top, 6)
                            .frame(maxWidth: .infinity, alignment: .top)
                        Spacer(minLength: 0)
                    }

                    VStack(spacing: 10) {
                        Spacer(minLength: 0)

                        if showCubeNet, useSmartCube {
                            CubeNetView(cube: session.liveCube, stickerSize: 10, gap: 1.2)
                                .animation(.easeInOut(duration: 0.12), value: session.liveCube.faceletsString)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }

                        // Hide bottom “Solved!” — the under-timer badge is enough.
                        if session.phase != .finished {
                            Text(session.hint)
                                .font(.footnote)
                                .foregroundStyle(session.isOffScramble ? Color.orange : Color.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .animation(.easeInOut(duration: 0.15), value: session.hint)
                                .frame(minHeight: 32)
                        }

                        if let tapPrompt {
                            Text(tapPrompt)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.bottom, 16)

                    timerBlock
                        .position(screenMid)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .modifier(DashboardPhaseGesture(
                    mode: dashboardGestureMode,
                    onTap: advancePhase,
                    onHoldChanged: beginHoldToStartIfNeeded,
                    onHoldEnded: completeHoldToStart,
                    onSwipeLeft: { applyFinishedSwipe(.delete) },
                    onSwipeRight: { applyFinishedSwipe(.dnf) },
                    onSwipeDown: { applyFinishedSwipe(.plusTwo) }
                ))
                .overlay(alignment: .bottom) {
                    if let finishedGestureToast {
                        Text(finishedGestureToast)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 28)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .animation(.snappy, value: finishedGestureToast)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.2), value: showCubeNet)
            .animation(.easeInOut(duration: 0.18), value: session.phase)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SessionToolbarMenu(
                        history: history,
                        onNewSession: { showingNewSessionSheet = true },
                        onEditSession: { sessionToEdit = $0 }
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if useSmartCube {
                            Button(cube.isScanning ? "Stop scanning" : "Find my cube") {
                                cube.isScanning ? cube.stopScanning() : cube.startScanning()
                            }
                            if cube.connectedCube != nil {
                                Button("Disconnect", role: .destructive) {
                                    cube.disconnect()
                                }
                            }
                            if cube.connectedCube != nil {
                                Divider()
                                Button("Resync from cube", systemImage: "arrow.triangle.2.circlepath") {
                                    session.resyncFromCube()
                                }
                                Button("Calibrate cube as solved", systemImage: "checkmark.arrow.trianglehead.counterclockwise") {
                                    showingCalibrationConfirmation = true
                                }
                            }
                            Divider()
                        }
                        // Same scramble actions whether smart cube is on or off.
                        Button("New scramble", systemImage: "shuffle") {
                            session.newScramble()
                        }
                        .keyboardShortcut("n", modifiers: .command)
                        .disabled(session.phase == .solving || (useSmartCube && session.phase == .waitingForCube))
                        Button("Previous scramble", systemImage: "chevron.backward") {
                            session.usePreviousScramble()
                        }
                        .disabled(!session.canUsePreviousScramble || session.phase == .solving)
                        Button("Repeat scramble", systemImage: "arrow.counterclockwise") {
                            session.repeatCurrentScramble()
                        }
                        .disabled(session.scramble.isEmpty || session.phase == .solving)
                        Button("Copy scramble", systemImage: "doc.on.doc") {
                            copyCurrentScramble()
                        }
                        .disabled(session.scramble.isEmpty)
                    } label: {
                        HStack(spacing: 5) {
                            if useSmartCube {
                                if cube.isScanning {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Circle()
                                        .fill(cube.connectionColor)
                                        .frame(width: 7, height: 7)
                                }
                                Image(systemName: cube.connectionSymbol)
                                    .font(.body.weight(.medium))
                                    .symbolRenderingMode(.hierarchical)
                            } else {
                                Image(systemName: "hand.tap")
                                    .font(.body.weight(.medium))
                            }
                        }
                        .padding(.horizontal, 4)
                        .accessibilityLabel(useSmartCube ? cube.connectionTitle : "Manual timer")
                    }
                }
            }
            .alert(item: $cube.presentedDevice) { device in
                Alert(
                    title: Text(device.name),
                    message: Text(device.macDisplay.map { "Nearby GAN smart cube\n\($0)" }
                        ?? "Nearby GAN smart cube"),
                    primaryButton: .default(Text("Connect")) {
                        cube.connect(to: device)
                    },
                    secondaryButton: .cancel {
                        cube.stopScanning()
                    }
                )
            }
        }
    }

    private var solvingScreen: some View {
        GeometryReader { geo in
            let screenMid = Self.deviceScreenCenter(in: geo)
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                timerReadout
                    .position(screenMid)

                if !useSmartCube {
                    VStack {
                        Spacer()
                        Text("Tap to stop")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 28)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture {
                if !useSmartCube {
                    session.stopSolveManually()
                }
            }
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .toolbar(.hidden, for: .navigationBar, .tabBar)
    }

    /// Center of the physical display, expressed in `geo`’s local coordinates.
    private static func deviceScreenCenter(in geo: GeometryProxy) -> CGPoint {
        let local = geo.frame(in: .global)
        let screen = UIScreen.main.bounds
        return CGPoint(
            x: screen.midX - local.minX,
            y: screen.midY - local.minY
        )
    }

    private var tapPrompt: String? {
        if !useSmartCube {
            switch session.phase {
            case .scrambling:
                return "Tap when scrambled"
            case .ready:
                if session.isInspecting {
                    if holdToStart {
                        return isHoldReady ? "Release to start" : "Inspect · hold to start"
                    }
                    return "Inspect · tap to start"
                }
                if holdToStart {
                    return isHoldReady ? "Release to start" : "Hold to start"
                }
                return "Tap to start"
            case .finished:
                return "Tap next · ← delete · → DNF · ↓ +2"
            default:
                return nil
            }
        }
        switch session.phase {
        case .waitingForCube:
            return "Tap anywhere to find your cube"
        case .solveCubeFirst:
            return "When the cube is solved, tap anywhere"
        case .scrambling:
            return "Tap anywhere when you’re ready"
        case .ready:
            if session.isInspecting {
                return "Inspect · turn any face to start"
            }
            return nil
        case .finished:
            return "Tap next · ← delete · → DNF · ↓ +2"
        default:
            return nil
        }
    }

    private func advancePhase() {
        if !useSmartCube {
            switch session.phase {
            case .waitingForCube, .solveCubeFirst:
                session.newScramble()
            case .scrambling:
                session.markScrambleDone()
            case .ready:
                // Hold-to-start is handled by the drag gesture when enabled.
                if !holdToStart {
                    session.startSolveManually()
                }
            case .finished:
                session.dismissFinishAndNext()
            default:
                break
            }
            return
        }

        switch session.phase {
        case .waitingForCube:
            cube.startScanning()
        case .solveCubeFirst:
            session.confirmSolvedForScramble()
        case .scrambling:
            session.markScrambleDone()
        case .finished:
            session.dismissFinishAndNext()
        default:
            break
        }
    }

    private func beginHoldToStartIfNeeded() {
        guard shouldUseHoldToStart, !isHoldingToStart else { return }
        isHoldingToStart = true
        isHoldReady = false
        holdStartTask?.cancel()
        holdStartTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, isHoldingToStart, shouldUseHoldToStart else { return }
            isHoldReady = true
            if hapticsEnabled {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
            }
        }
    }

    private func completeHoldToStart() {
        let ready = isHoldReady
        cancelHoldToStart()
        guard ready, !useSmartCube, session.phase == .ready else { return }
        session.startSolveManually()
    }

    private func cancelHoldToStart() {
        holdStartTask?.cancel()
        holdStartTask = nil
        isHoldingToStart = false
        isHoldReady = false
    }

    private func copyCurrentScramble() {
        UIPasteboard.general.string = session.scramble.joined(separator: " ")
    }

    private enum FinishedSwipeAction {
        case delete, dnf, plusTwo
    }

    private func applyFinishedSwipe(_ action: FinishedSwipeAction) {
        guard session.phase == .finished else { return }
        switch action {
        case .delete:
            // Soft confirm: first swipe arms, second swipe deletes (no modal).
            if deleteArmed {
                clearDeleteArm()
                history.deleteLast()
                latestPenalty = .none
                showFinishedToast("Deleted")
                session.dismissFinishAndNext()
                if hapticsEnabled {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            } else {
                armDelete()
            }
        case .dnf:
            clearDeleteArm()
            let next = history.togglePenaltyOnLatest(.dnf)
            latestPenalty = next
            showFinishedToast(next == .dnf ? "DNF" : "Cleared")
            if hapticsEnabled {
                if next == .dnf {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                } else {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
        case .plusTwo:
            clearDeleteArm()
            let next = history.togglePenaltyOnLatest(.plusTwo)
            latestPenalty = next
            showFinishedToast(next == .plusTwo ? "+2" : "Cleared")
            if hapticsEnabled {
                UIImpactFeedbackGenerator(style: next == .plusTwo ? .medium : .light).impactOccurred()
            }
        }
    }

    private func armDelete() {
        deleteArmTask?.cancel()
        deleteArmed = true
        showFinishedToast("Swipe again to delete", duration: 2.0)
        if hapticsEnabled {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        deleteArmTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            if deleteArmed {
                deleteArmed = false
            }
        }
    }

    private func clearDeleteArm() {
        deleteArmTask?.cancel()
        deleteArmTask = nil
        if deleteArmed, finishedGestureToast == "Swipe again to delete" {
            finishedGestureToast = nil
        }
        deleteArmed = false
    }

    private func showFinishedToast(_ text: String, duration: Double = 1.2) {
        finishedGestureToast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            if finishedGestureToast == text {
                finishedGestureToast = nil
            }
        }
    }

    // MARK: - Pieces

    private var timerBlock: some View {
        VStack(spacing: 8) {
            timerReadout

            // Only mount this row when it has content — an empty HStack still eats
            // VStack spacing in touch mode (no Solved / moves), pushing Ao5·Ao12 down.
            if showsTimerStatusRow {
                HStack(spacing: 12) {
                    if useSmartCube, showMoveCount, session.phase == .solving || session.phase == .finished {
                        Text("\(session.solveMoveCount) moves")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if useSmartCube,
                       showTPSBadge,
                       session.phase == .finished,
                       let finishTime = session.finishTime,
                       finishTime > 0,
                       session.solveMoveCount > 0 {
                        Text(String(format: "%.1f TPS", Double(session.solveMoveCount) / finishTime))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if useSmartCube, session.phase != .waitingForCube {
                        Label(
                            session.isSolved ? "Solved" : "Unsolved",
                            systemImage: session.isSolved ? "checkmark.seal.fill" : "cube"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(session.isSolved ? Color.green : Color.secondary)
                        .contentTransition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.15), value: session.isSolved)
            }

            // PB only — no faster/slower-than-last clutter.
            if session.phase == .finished, isCurrentSolvePersonalBest {
                Label("New personal best", systemImage: "trophy.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.yellow)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if latestPenalty != .none, session.phase == .finished {
                Text(latestPenalty == .plusTwo ? "+2" : "DNF")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if showAveragesOnTimer,
               session.phase != .solving,
               session.phase != .waitingForCube,
               let averagesLine {
                Text(averagesLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
            }
        }
    }

    /// Smart-cube status badges (moves / TPS / solved). Always empty in touch mode.
    private var showsTimerStatusRow: Bool {
        guard useSmartCube else { return false }
        if session.phase != .waitingForCube { return true }
        if showMoveCount, session.phase == .solving || session.phase == .finished { return true }
        return false
    }

    private var averagesLine: String? {
        let ao5 = history.averageOfFive.map { "Ao5 \(SolveTimeFormatter.string($0))" }
        let ao12 = history.averageOfTwelve.map { "Ao12 \(SolveTimeFormatter.string($0))" }
        switch (ao5, ao12) {
        case let (a?, b?): return "\(a) · \(b)"
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    private var timerReadout: some View {
        Group {
            if hideTimeWhileSolving, session.phase == .solving {
                // Real circles — monospaced "…" renders as ugly square blobs at timer size.
                HStack(spacing: 16) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 14, height: 14)
                    }
                }
                .frame(minHeight: 72)
                .accessibilityLabel("Timer")
                .accessibilityValue("Hidden while solving")
            } else {
                Text(formattedTime)
                    .font(timerDisplayFont)
                    .monospacedDigit()
                    .tracking(timerFont == "rounded" ? 1.5 : -1)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.45)
                    .foregroundStyle(timerReadoutColor)
                    .accessibilityLabel(session.phase == .finished ? "Solve time" : "Timer")
                    .accessibilityValue(formattedTime)
            }
        }
    }

    private var timerReadoutColor: Color {
        // Manual (no cube) hold-to-start: black → red while holding → green only when safe to release.
        if shouldUseHoldToStart {
            if isHoldReady { return .green }
            if isHoldingToStart { return .red }
            return Color.primary
        }

        // Smart cube / tap start: green when clear to start; orange late in inspection.
        if session.phase == .ready {
            if session.isStartReady {
                return .green
            }
            if session.isInspecting {
                if let remaining = session.inspectionRemaining, remaining <= 3 {
                    return .orange
                }
                return Color.primary
            }
        }
        if session.phase == .finished {
            return Color.accentColor
        }
        return Color.primary
    }

    private var timerDisplayFont: Font {
        switch timerFont {
        case "rounded":
            return .system(size: 76, weight: .ultraLight, design: .rounded)
        case "heavy":
            return .system(size: 70, weight: .bold, design: .monospaced)
        default: // lcd
            return .system(size: 72, weight: .medium, design: .monospaced)
        }
    }

    private var formattedTime: String {
        // Post-scramble inspection countdown.
        if session.phase == .ready, let remaining = session.inspectionRemaining {
            return formatInspection(remaining)
        }
        let t = session.finishTime ?? session.elapsed
        return formatTimer(t)
    }

    private func formatInspection(_ remaining: TimeInterval) -> String {
        let value = max(0, remaining)
        // Whole seconds while inspecting feels cleaner; show tenths under 3s.
        if value > 3 {
            return String(format: "%.0f", ceil(value - 0.001))
        }
        return String(format: "%.1f", value)
    }

    private func formatTimer(_ t: TimeInterval) -> String {
        let useMilli = timerPrecision == "milli"
        if t < 60 {
            return String(format: useMilli ? "%.3f" : "%.2f", t)
        }
        let minutes = Int(t) / 60
        let seconds = t.truncatingRemainder(dividingBy: 60)
        return String(
            format: useMilli ? "%d:%06.3f" : "%d:%05.2f",
            minutes,
            seconds
        )
    }

    @ViewBuilder
    private var scrambleBlock: some View {
        switch session.phase {
        case .scrambling, .ready, .finished:
            ScrambleFlowView(
                tokens: session.scramble,
                expandedProgress: session.scrambleProgress,
                dimCompleted: session.phase == .scrambling
            )
            .frame(maxWidth: .infinity)
            .animation(.easeInOut(duration: 0.15), value: session.scrambleProgress)
            .contextMenu {
                Button("Copy scramble", systemImage: "doc.on.doc", action: copyCurrentScramble)
                Button("New scramble", systemImage: "shuffle") {
                    session.newScramble()
                }
                Button("Previous scramble", systemImage: "chevron.backward") {
                    session.usePreviousScramble()
                }
                .disabled(!session.canUsePreviousScramble)
                if !session.scramble.isEmpty {
                    Button("Repeat scramble", systemImage: "arrow.counterclockwise") {
                        session.repeatCurrentScramble()
                    }
                }
            }
            .accessibilityHint("Touch and hold for scramble actions")

        case .waitingForCube, .solveCubeFirst, .solving:
            EmptyView()
        }
    }

}

// MARK: - Phase advance / hold-to-start / finished swipes

/// Tap advances phases; hold-to-start in manual ready; finished uses directional swipes.
private struct DashboardPhaseGesture: ViewModifier {
    enum Mode {
        case tap
        case holdToStart
        case finishedSwipes
    }

    let mode: Mode
    let onTap: () -> Void
    let onHoldChanged: () -> Void
    let onHoldEnded: () -> Void
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void
    let onSwipeDown: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        switch mode {
        case .holdToStart:
            content.gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in onHoldChanged() }
                    .onEnded { _ in onHoldEnded() }
            )
        case .finishedSwipes:
            content.gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let distance = hypot(dx, dy)
                        // Light tap → next scramble.
                        if distance < 24 {
                            onTap()
                            return
                        }
                        if abs(dx) > abs(dy) {
                            if dx < -40 {
                                onSwipeLeft()   // right → left: delete
                            } else if dx > 40 {
                                onSwipeRight()  // left → right: DNF
                            }
                        } else if dy > 40 {
                            onSwipeDown()       // up → down: +2
                        }
                    }
            )
        case .tap:
            content.onTapGesture(perform: onTap)
        }
    }
}

// MARK: - Scramble chips (wrapping)

private struct ScrambleFlowView: View {
    let tokens: [String]
    let expandedProgress: Int
    let dimCompleted: Bool

    var body: some View {
        let completedTokens = tokenCompletionCount()

        FlowLayout(spacing: 8, alignment: .center) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { index, token in
                let done = dimCompleted && index < completedTokens
                let current = dimCompleted && index == completedTokens
                Text(token)
                    .font(.system(.body, design: .monospaced).weight(current ? .bold : .semibold))
                    .foregroundStyle(
                        done
                            ? Color.secondary.opacity(0.4)
                            : (current ? Color.accentColor : Color.primary)
                    )
            }
        }
    }

    private func tokenCompletionCount() -> Int {
        var expandedIndex = 0
        var completed = 0
        for token in tokens {
            let quarters = Cube333.expandToQuarterTurns([token]).count
            if expandedIndex + quarters <= expandedProgress {
                expandedIndex += quarters
                completed += 1
            } else {
                break
            }
        }
        return completed
    }
}

/// Wrapping layout; supports leading or center row alignment.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var alignment: HorizontalAlignment = .leading

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let result = arrange(maxWidth: maxWidth, subviews: subviews)
        let width = maxWidth.isFinite ? maxWidth : result.contentWidth
        return CGSize(width: width, height: result.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(maxWidth: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            guard index < subviews.count else { break }
            let size = subviews[index].sizeThatFits(.unspecified)
            subviews[index].place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(size)
            )
        }
    }

    private struct Arrangement {
        var origins: [CGPoint]
        var height: CGFloat
        var contentWidth: CGFloat
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> Arrangement {
        struct Item { var size: CGSize; var index: Int }
        var rows: [[Item]] = [[]]
        var rowWidths: [CGFloat] = [0]
        var rowHeights: [CGFloat] = [0]
        let finite = maxWidth.isFinite && maxWidth > 0

        for (index, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            let currentWidth = rowWidths[rowWidths.count - 1]
            let nextWidth = currentWidth == 0 ? size.width : currentWidth + spacing + size.width
            if finite, currentWidth > 0, nextWidth > maxWidth {
                rows.append([Item(size: size, index: index)])
                rowWidths.append(size.width)
                rowHeights.append(size.height)
            } else {
                rows[rows.count - 1].append(Item(size: size, index: index))
                rowWidths[rowWidths.count - 1] = nextWidth
                rowHeights[rowHeights.count - 1] = max(rowHeights[rowHeights.count - 1], size.height)
            }
        }

        var origins = Array(repeating: CGPoint.zero, count: subviews.count)
        var y: CGFloat = 0
        var contentWidth: CGFloat = 0

        for rowIndex in rows.indices {
            let row = rows[rowIndex]
            let rowWidth = rowWidths[rowIndex]
            contentWidth = max(contentWidth, rowWidth)
            var x: CGFloat = 0
            if finite, alignment == .center {
                x = max((maxWidth - rowWidth) / 2, 0)
            }
            for item in row {
                origins[item.index] = CGPoint(x: x, y: y)
                x += item.size.width + spacing
            }
            y += rowHeights[rowIndex]
            if rowIndex < rows.count - 1 {
                y += spacing
            }
        }

        return Arrangement(
            origins: origins,
            height: y,
            contentWidth: max(contentWidth, 0)
        )
    }
}

private struct LiquidGlassTabBarModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        }
    }
}

private extension View {
    func liquidGlassTabBar() -> some View {
        modifier(LiquidGlassTabBarModifier())
    }
}

#Preview {
    ContentView()
}
