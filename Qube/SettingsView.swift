//
//  SettingsView.swift
//  Qube
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var cube: QubeBluetoothManager
    @ObservedObject var history: SolveHistory

    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("showCubeNet") private var showCubeNet = true
    @AppStorage("scrambleLength") private var scrambleLength = 20
    @AppStorage("accentColor") private var accentColorName = "blue"
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("keepScreenOn") private var keepScreenOn = true
    @AppStorage("timerFont") private var timerFont = "lcd"
    @AppStorage("showMoveCount") private var showMoveCount = true
    @AppStorage("showTPSBadge") private var showTPSBadge = false
    @AppStorage("useSmartCube") private var useSmartCube = true

    // Timer QoL — ContentView / session should read these same keys.
    @AppStorage("hideTimeWhileSolving") private var hideTimeWhileSolving = false
    @AppStorage("showAveragesOnTimer") private var showAveragesOnTimer = true
    @AppStorage("timerPrecision") private var timerPrecision = "centi"
    @AppStorage("holdToStart") private var holdToStart = true
    /// Ignore solves shorter than this many milliseconds (0 = off). Manual + smart cube.
    @AppStorage("ignoreSolvesUnderMs") private var ignoreSolvesUnderMs = 500
    @AppStorage("inspectionSeconds") private var inspectionSeconds = 0

    @State private var showingClearConfirmation = false
    @State private var showingResetConfirmation = false
    @State private var showingExport = false
    @State private var exportText = ""
    @State private var copiedExport = false
    @State private var deleteUnderThreshold: Double = 10
    @State private var deleteOverThreshold: Double = 30
    @State private var showingDeleteUnderConfirm = false
    @State private var showingDeleteOverConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                cubeSection
                timerSection
                scrambleSection
                appearanceSection
                feedbackSection
                defaultsSection
                dataSection
                aboutSection
                acknowledgmentsSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .alert("Clear this session?", isPresented: $showingClearConfirmation) {
                Button("Clear", role: .destructive) { history.clear() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Deletes \(history.records.count) solve\(history.records.count == 1 ? "" : "s") from “\(history.currentSessionName)”. Other sessions are kept.")
            }
            .alert("Delete solves under threshold?", isPresented: $showingDeleteUnderConfirm) {
                Button("Delete \(history.countSolves(under: deleteUnderThreshold))", role: .destructive) {
                    _ = history.deleteSolves(under: deleteUnderThreshold)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes solves under \(formatThreshold(deleteUnderThreshold)) in “\(history.currentSessionName)” (raw times). This cannot be undone.")
            }
            .alert("Delete solves over threshold?", isPresented: $showingDeleteOverConfirm) {
                Button("Delete \(history.countSolves(over: deleteOverThreshold))", role: .destructive) {
                    _ = history.deleteSolves(over: deleteOverThreshold)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes solves over \(formatThreshold(deleteOverThreshold)) in “\(history.currentSessionName)” (raw times). This cannot be undone.")
            }
            .confirmationDialog(
                "Restore default settings?",
                isPresented: $showingResetConfirmation,
                titleVisibility: .visible
            ) {
                Button("Restore Defaults", role: .destructive, action: restoreDefaults)
            } message: {
                Text("Your solve history and cube connection are not affected.")
            }
            .sheet(isPresented: $showingExport) {
                NavigationStack {
                    ScrollView {
                        Text(exportText)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .textSelection(.enabled)
                    }
                    .navigationTitle("Export")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") { showingExport = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(copiedExport ? "Copied" : "Copy", action: copyExport)
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .sensoryFeedback(.success, trigger: copiedExport) { _, isCopied in
                hapticsEnabled && isCopied
            }
        }
    }

    // MARK: - Sections

    private var cubeSection: some View {
        Section {
            Toggle("Use smart cube", isOn: $useSmartCube)

            if useSmartCube {
                LabeledContent("Status") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(cube.connectionColor)
                            .frame(width: 8, height: 8)
                        Text(cube.connectionTitle)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }

                if cube.connectedCube != nil {
                    LabeledContent(
                        "Battery",
                        value: cube.batteryPercent.map { "\($0)%" } ?? "—"
                    )
                }

                Text(cube.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if cube.isStreamLive {
                    LabeledContent("Move stream", value: "Live")
                }

                if cube.connectedCube == nil {
                    Button {
                        if cube.isScanning {
                            cube.stopScanning()
                        } else if cube.lastDevice != nil {
                            cube.reconnectLastCube()
                        } else {
                            cube.startScanning()
                        }
                    } label: {
                        HStack {
                            Text(cube.isScanning ? "Stop scanning" : cube.lastDevice == nil ? "Find my cube" : "Reconnect cube")
                            Spacer()
                            if cube.isScanning || cube.isConnecting {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(cube.isConnecting)

                    if cube.lastDevice != nil, !cube.isScanning, !cube.isConnecting {
                        Button("Find a different cube") { cube.startScanning() }
                    }
                } else {
                    Button("Refresh cube state") { cube.requestCubeState() }
                    Button("Disconnect", role: .destructive) {
                        cube.disconnect()
                    }
                }
            } else {
                Text("Manual timer — scramble any cube, tap to start and stop.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Picker("Ignore solves under", selection: $ignoreSolvesUnderMs) {
                Text("Off").tag(0)
                Text("0.2s").tag(200)
                Text("0.5s").tag(500)
                Text("1s").tag(1000)
                Text("2s").tag(2000)
                Text("3s").tag(3000)
                Text("5s").tag(5000)
            }
        } header: {
            Text("Cube")
        } footer: {
            if useSmartCube {
                Text("Connect a GAN smart cube over Bluetooth. Solves shorter than the threshold (accidental starts) are discarded.")
            } else {
                Text("Manual timer for any physical puzzle. Solves shorter than the threshold (accidental stops) are discarded.")
            }
        }
    }

    private var timerSection: some View {
        Section {
            if useSmartCube {
                Toggle("Show cube state", isOn: $showCubeNet)
            }
            Toggle("Show move count", isOn: $showMoveCount)
            Toggle("Show TPS on finish", isOn: $showTPSBadge)
            Toggle("Hide time while solving", isOn: $hideTimeWhileSolving)
            Toggle("Show averages on timer", isOn: $showAveragesOnTimer)

            Picker("Precision", selection: $timerPrecision) {
                Text("Centi (0.01)").tag("centi")
                Text("Milli (0.001)").tag("milli")
            }

            Picker("Timer typeface", selection: $timerFont) {
                Text("LCD mono").tag("lcd")
                Text("Rounded light").tag("rounded")
                Text("Heavy mono").tag("heavy")
            }

            if !useSmartCube {
                Toggle("Hold to start", isOn: $holdToStart)
            }

            Picker("Inspection", selection: $inspectionSeconds) {
                Text("Off").tag(0)
                Text("8 seconds").tag(8)
                Text("12 seconds").tag(12)
                Text("15 seconds").tag(15)
            }
        } header: {
            Text("Timer")
        } footer: {
            if inspectionSeconds > 0 {
                Text("Countdown starts when the scramble is complete. Timer turns green when you’re clear to start. 8s / 12s cues use haptics when enabled.")
            } else if !useSmartCube, holdToStart {
                Text("Manual mode: hold briefly until ready, then release to start.")
            } else if useSmartCube {
                Text("Cube state is a live 2D net of the tracked model. Hide time and averages stay off the solving screen.")
            } else {
                Text("In manual mode, tap to start and tap again to stop.")
            }
        }
    }

    private var scrambleSection: some View {
        Section {
            Picker("Scramble length", selection: $scrambleLength) {
                Text("12 moves").tag(12)
                Text("15 moves").tag(15)
                Text("20 moves").tag(20)
                Text("25 moves").tag(25)
                Text("30 moves").tag(30)
            }

            LabeledContent("Notation") {
                Text("WCA (URFDLB)")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Scramble")
        } footer: {
            Text("Longer scrambles are better for serious sessions; shorter ones for warm-ups.")
        }
    }

    private var appearanceSection: some View {
        Section {
            Picker("Theme", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)

            Picker("Accent color", selection: $accentColorName) {
                ForEach(AppAccent.all) { option in
                    Text(option.label).tag(option.id)
                }
            }
        } header: {
            Text("Appearance")
        }
    }

    private var feedbackSection: some View {
        Section {
            Toggle("Haptics", isOn: $hapticsEnabled)
            Toggle("Keep screen awake while solving", isOn: $keepScreenOn)
        } header: {
            Text("Feedback & focus")
        } footer: {
            Text("Prevents the display from dimming between the first turn and solve completion.")
        }
    }

    private var defaultsSection: some View {
        Section {
            Button("Restore default settings") {
                showingResetConfirmation = true
            }
        } header: {
            Text("Defaults")
        } footer: {
            Text("Resets appearance and timer preferences without touching your solve history.")
        }
    }

    private var dataSection: some View {
        Section {
            LabeledContent("Session", value: history.currentSessionDisplayTitle)
            LabeledContent("Solves in session", value: "\(history.records.count)")
            LabeledContent("Total cubing time", value: formatTotal(history.totalSolveTime))
            LabeledContent("Total moves", value: "\(history.totalMoves)")

            Button("Export solve history") {
                exportText = buildExport()
                showingExport = true
            }
            .disabled(history.records.isEmpty)

            Button("Copy history as text") {
                exportText = buildExport()
                copyExport()
            }
            .disabled(history.records.isEmpty)

            Button("Copy csTimer-style times") {
                exportText = buildCsTimerTimes()
                copyExport()
            }
            .disabled(history.records.isEmpty)

            Picker("Delete under", selection: $deleteUnderThreshold) {
                ForEach(deleteThresholdOptions, id: \.self) { t in
                    Text(formatThreshold(t)).tag(t)
                }
            }
            Button(
                "Delete \(history.countSolves(under: deleteUnderThreshold)) under \(formatThreshold(deleteUnderThreshold))",
                role: .destructive
            ) {
                showingDeleteUnderConfirm = true
            }
            .disabled(history.countSolves(under: deleteUnderThreshold) == 0)

            Picker("Delete over", selection: $deleteOverThreshold) {
                ForEach(deleteThresholdOptions, id: \.self) { t in
                    Text(formatThreshold(t)).tag(t)
                }
            }
            Button(
                "Delete \(history.countSolves(over: deleteOverThreshold)) over \(formatThreshold(deleteOverThreshold))",
                role: .destructive
            ) {
                showingDeleteOverConfirm = true
            }
            .disabled(history.countSolves(over: deleteOverThreshold) == 0)

            Button("Clear session times", role: .destructive) {
                showingClearConfirmation = true
            }
            .disabled(history.records.isEmpty)

        } header: {
            Text("Data")
        } footer: {
            Text("Current session only. Threshold deletes use raw times (before +2). Export is csTimer-friendly.")
        }
    }

    private var deleteThresholdOptions: [Double] {
        [5, 8, 10, 12, 15, 20, 25, 30, 45, 60]
    }

    private func formatThreshold(_ t: Double) -> String {
        if t == t.rounded() { return "\(Int(t))s" }
        return String(format: "%.1fs", t)
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("App", value: "Qube")
            LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
            LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")

            Link("GitHub", destination: URL(string: "https://github.com/Evan-Lowry/Qube")!)
        } header: {
            Text("About")
        }
    }

    private var acknowledgmentsSection: some View {
        Section {
            Text(
                "Qube is built with a lot of help from the cubing and open-source communities. "
                + "Protocol work, cube math, and many of the algorithms you practice here come from people who shared their research freely. "
                + "Thank you. This app wouldn’t exist without that."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)

            Link(destination: URL(string: "https://github.com/afedotov/gan-web-bluetooth")!) {
                acknowledgmentRow(
                    title: "gan-web-bluetooth",
                    detail: "GAN smart-cube BLE protocol (Gen2-4), encryption, facelets"
                )
            }

            Link(destination: URL(string: "https://github.com/hkociemba/RubiksCube-TwophaseSolver")!) {
                acknowledgmentRow(
                    title: "Kociemba cubie model",
                    detail: "Move tables and facelet conventions used by the cube engine"
                )
            }

            Link(destination: URL(string: "https://www.speedsolving.com/wiki/")!) {
                acknowledgmentRow(
                    title: "SpeedSolving Wiki",
                    detail: "OLL / PLL case names and standard community numbering"
                )
            }

            Link(destination: URL(string: "https://github.com/d4m4s74/Cube-Solver")!) {
                acknowledgmentRow(
                    title: "Cube-Solver alg data",
                    detail: "Seed OLL / PLL lists that fed the Practice catalog"
                )
            }

            acknowledgmentRow(
                title: "Apple SwiftUI, Charts & CoreBluetooth",
                detail: "UI, stats charts, and Bluetooth stack"
            )
        } header: {
            Text("Acknowledgments")
        } footer: {
            Text(
                "Links open in Safari. Practice algs and diagrams are adapted from community sources and may differ from any one site. "
                + "Credit original authors if you re-share their work."
            )
        }
    }

    private func acknowledgmentRow(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.accentColor)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Export

    /// Numbered csTimer-ish export with scramble on the same line.
    private func buildExport() -> String {
        let dateLine = Date().formatted(date: .abbreviated, time: .shortened)
        var lines: [String] = [
            "// Qube export - \(dateLine)",
            "// solves: \(history.records.count)",
            "",
        ]
        for (i, r) in history.records.enumerated() {
            let time = exportTimeLabel(r)
            let scramble = r.scrambleText
            let favorite = r.isFavorite ? " ★" : ""
            if scramble.isEmpty {
                lines.append("\(i + 1). \(time)\(favorite)")
            } else {
                lines.append("\(i + 1). \(time)   // \(scramble)\(favorite)")
            }
            if r.hasSolutionMoves {
                lines.append("   // solution: \(r.solutionMovesText)")
            }
            if !r.note.isEmpty {
                lines.append("   // note: \(r.note)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Comma-separated times for pasting into csTimer and similar tools.
    private func buildCsTimerTimes() -> String {
        history.records
            .map(exportTimeLabel)
            .joined(separator: ", ")
    }

    /// Raw duration with WCA-style markers: `12.34`, `12.34+`, or `DNF`.
    private func exportTimeLabel(_ record: SolveRecord) -> String {
        switch record.penalty {
        case .none:
            return SolveTimeFormatter.string(record.duration)
        case .plusTwo:
            return SolveTimeFormatter.string(record.duration) + "+"
        case .dnf:
            return "DNF"
        }
    }

    private func formatTotal(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    private func copyExport() {
        UIPasteboard.general.string = exportText
        copiedExport = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedExport = false
        }
    }

    private func restoreDefaults() {
        appearance = "system"
        showCubeNet = true
        scrambleLength = 20
        accentColorName = "blue"
        hapticsEnabled = true
        keepScreenOn = true
        timerFont = "lcd"
        showMoveCount = true
        showTPSBadge = false
        useSmartCube = true
        hideTimeWhileSolving = false
        showAveragesOnTimer = true
        timerPrecision = "centi"
        holdToStart = true
        ignoreSolvesUnderMs = 500
        inspectionSeconds = 0
    }
}

// MARK: - Accent

enum AppAccent {
    struct Option: Identifiable {
        let id: String
        let label: String
    }

    static let all: [Option] = [
        .init(id: "blue", label: "Blue"),
        .init(id: "purple", label: "Purple"),
        .init(id: "pink", label: "Pink"),
        .init(id: "red", label: "Red"),
        .init(id: "orange", label: "Orange"),
        .init(id: "yellow", label: "Yellow"),
        .init(id: "green", label: "Green"),
        .init(id: "mint", label: "Mint"),
        .init(id: "teal", label: "Teal"),
        .init(id: "indigo", label: "Indigo"),
    ]

    static func color(named name: String) -> Color {
        switch name {
        case "purple": return .purple
        case "pink": return .pink
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "mint": return .mint
        case "teal": return .teal
        case "indigo": return .indigo
        default: return .blue
        }
    }
}
