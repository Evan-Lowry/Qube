//
//  PracticeView.swift
//  Qube
//

import Combine
import SwiftUI

struct PracticeView: View {
    @ObservedObject var cube: QubeBluetoothManager

    @AppStorage("scrambleLength") private var scrambleLength = 20
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("useSmartCube") private var useSmartCube = true

    @State private var scramble: [String] = []
    @State private var previousScramble: [String] = []
    @State private var practiceLength: Int?
    @State private var category: CFOPCategory = .all
    @State private var searchText = ""
    @State private var path = NavigationPath()
    @AppStorage("practiceFavoriteAlgs") private var favoriteRaw = ""

    private var favorites: Set<String> {
        Set(favoriteRaw.split(separator: ",").map(String.init))
    }

    private var effectiveLength: Int {
        practiceLength ?? scrambleLength
    }

    private var scrambledCube: Cube333 {
        Cube333.solved.applying(scramble)
    }

    private var filteredCases: [CFOPCase] {
        CFOPCatalog.cases(in: category).filter { item in
            if searchText.isEmpty { return true }
            let q = searchText.lowercased()
            return item.name.lowercased().contains(q)
                || item.preferredAlgorithm.lowercased().contains(q)
                || item.defaultAlgorithm.lowercased().contains(q)
                || item.category.lowercased().contains(q)
                || item.algorithms.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                scrambleSection
                drillsSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Practice")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Search cases or algs")
            .navigationDestination(for: String.self) { id in
                if let item = CFOPCatalog.allCases.first(where: { $0.id == id }) {
                    DrillDetailView(
                        item: item,
                        cube: cube,
                        useSmartCube: useSmartCube,
                        hapticsEnabled: hapticsEnabled,
                        isFavorite: favorites.contains(item.id),
                        onToggleFavorite: { toggleFavorite(item.id) }
                    )
                } else {
                    Text("Case not found")
                }
            }
            .onAppear {
                if scramble.isEmpty { generateScramble() }
            }
        }
    }

    private var scrambleSection: some View {
        Section {
            VStack(spacing: 12) {
                Text(scramble.joined(separator: " "))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                    .contentTransition(.opacity)

                CubeNetView(cube: scrambledCube, stickerSize: 8.5, gap: 1)
                    .id(scramble)

                Picker("Length", selection: practiceLengthBinding) {
                    Text("12").tag(12)
                    Text("15").tag(15)
                    Text("20").tag(20)
                    Text("25").tag(25)
                    Text("30").tag(30)
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = scramble.joined(separator: " ")
                    } label: {
                        scrambleActionLabel("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    Button(action: restorePreviousScramble) {
                        scrambleActionLabel("Prev", systemImage: "chevron.backward")
                    }
                    .buttonStyle(.bordered)
                    .disabled(previousScramble.isEmpty)

                    Button(action: generateScramble) {
                        scrambleActionLabel("New", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.regular)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Quick scramble")
        } footer: {
            Text("Untimed warm-ups. Timed solves live on the Timer tab.")
        }
    }

    private var practiceLengthBinding: Binding<Int> {
        Binding(get: { effectiveLength }, set: { practiceLength = $0 })
    }

    /// Centers icon + title inside equal-width bordered buttons.
    private func scrambleActionLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title)
        }
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: .infinity, alignment: .center)
        .contentShape(Rectangle())
    }

    private var drillsSection: some View {
        Section {
            Picker("Category", selection: $category) {
                ForEach(CFOPCategory.allCases) { cat in
                    Text(cat.rawValue).tag(cat)
                }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            if filteredCases.isEmpty {
                ContentUnavailableView(
                    "No cases",
                    systemImage: "magnifyingglass",
                    description: Text("Try another category or clear search.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredCases) { item in
                    NavigationLink(value: item.id) {
                        HStack(spacing: 12) {
                            caseIcon(for: item)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.name)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if favorites.contains(item.id) {
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.yellow)
                                    }
                                }
                                Text(item.preferredAlgorithm)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if let summary = pbSummary(for: item.id) {
                                    Text(summary)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                } else if item.algorithms.count > 1 {
                                    Text("\(item.algorithms.count) variants")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = item.preferredAlgorithm
                        } label: {
                            Label("Copy primary alg", systemImage: "doc.on.doc")
                        }
                        Button {
                            toggleFavorite(item.id)
                        } label: {
                            Label(
                                favorites.contains(item.id) ? "Remove favorite" : "Favorite",
                                systemImage: favorites.contains(item.id) ? "star.slash" : "star"
                            )
                        }
                    }
                }
            }
        } header: {
            Text("CFOP cases")
        } footer: {
            Text("\(filteredCases.count) cases · full OLL / PLL / F2L plus triggers. Star favorites from the context menu or drill screen.")
        }
    }

    private func caseIcon(for item: CFOPCase) -> some View {
        CaseIconView(facelets: item.preferredSetupFacelets, faceSide: 32)
    }

    private func pbSummary(for caseId: String) -> String? {
        let pbs = DrillPBStore.shared.allPBs(for: caseId)
        guard !pbs.isEmpty else { return nil }
        // Prefer showing 5 and 10 if present; otherwise list up to 3.
        let preferred = [5, 10, 3, 25]
        var parts: [String] = []
        for reps in preferred {
            if let t = pbs.first(where: { $0.reps == reps })?.time {
                parts.append("\(reps)× \(formatPB(t))")
            }
            if parts.count >= 2 { break }
        }
        if parts.isEmpty {
            parts = pbs.prefix(2).map { "\($0.reps)× \(formatPB($0.time))" }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func formatPB(_ t: TimeInterval) -> String {
        if t < 60 { return String(format: "%.2f", t) }
        return String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }

    private func toggleFavorite(_ id: String) {
        var set = favorites
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        favoriteRaw = set.sorted().joined(separator: ",")
    }

    private func generateScramble() {
        withAnimation(.easeInOut(duration: 0.16)) {
            if !scramble.isEmpty { previousScramble = scramble }
            scramble = Cube333.generateScramble(length: max(effectiveLength, 1))
        }
    }

    private func restorePreviousScramble() {
        guard !previousScramble.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            let current = scramble
            scramble = previousScramble
            previousScramble = current
        }
    }
}

// MARK: - Per-alg set PBs (by rep count)

/// Personal bests for timed drill sets. Keyed by case id + target rep count
/// (e.g. Sune ×5 and Sune ×10 are separate PBs).
@MainActor
final class DrillPBStore: ObservableObject {
    static let shared = DrillPBStore()

    @Published private(set) var bests: [String: TimeInterval] = [:]

    private let defaultsKey = "practiceDrillPBs.v1"

    private init() {
        load()
    }

    func pb(caseId: String, reps: Int) -> TimeInterval? {
        bests[Self.key(caseId: caseId, reps: reps)]
    }

    /// Records a finished set. Returns `true` if this is a new personal best.
    @discardableResult
    func record(caseId: String, reps: Int, time: TimeInterval) -> Bool {
        guard time.isFinite, time > 0, reps > 0 else { return false }
        let k = Self.key(caseId: caseId, reps: reps)
        if let existing = bests[k], time >= existing - 0.000_5 {
            return false
        }
        bests[k] = time
        save()
        return true
    }

    func allPBs(for caseId: String) -> [(reps: Int, time: TimeInterval)] {
        bests.compactMap { key, time -> (Int, TimeInterval)? in
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0] == caseId, let reps = Int(parts[1]) else { return nil }
            return (reps, time)
        }
        .sorted { $0.0 < $1.0 }
    }

    private static func key(caseId: String, reps: Int) -> String {
        "\(caseId)|\(reps)"
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: TimeInterval].self, from: data) else {
            return
        }
        bests = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(bests) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}

// MARK: - Alg tracker (state-based)

/// Counts full algorithm executions by **net cube state**, so fingertricks that
/// differ in notation but match the alg (e.g. `U2` as `U' U'`, wide/slice paths
/// that land the same) still count. Works with face / slice / rotation tokens
/// once the local model can apply them; BLE usually feeds outer-face moves.
@MainActor
private final class AlgSequenceMatcher: ObservableObject {
    @Published private(set) var progress = 0
    @Published private(set) var targetCount = 0
    @Published private(set) var lastMove = ""
    @Published private(set) var status = "Do the algorithm anytime"
    @Published private(set) var liveCube: Cube333 = .solved

    private var algTokens: [String] = []
    /// Cube state at the start of the current rep.
    private var repStart: Cube333 = .solved
    private(set) var trackable = false

    var fraction: Double {
        // Soft progress: 0 while working, 1 flash handled by status text.
        trackable && targetCount > 0 ? min(0.95, Double(progress) / Double(max(targetCount, 1))) : 0
    }

    func configure(tokens: [String]) {
        algTokens = tokens
        trackable = Cube333.canApplyAll(tokens)
        // Approximate step count for UI only (outer-face expansion where possible).
        targetCount = max(Cube333.expandToQuarterTurns(tokens).count, tokens.count)
        reset()
    }

    func reset() {
        progress = 0
        lastMove = ""
        liveCube = .solved
        repStart = .solved
        status = trackable ? "Do the algorithm anytime" : "Manual timing"
    }

    /// Call when a timed set begins so the first rep is measured from the live cube.
    func beginSet(from cube: Cube333 = .solved) {
        liveCube = cube
        repStart = cube
        progress = 0
        status = trackable ? "Listening for a full alg…" : "Manual timing"
    }

    @discardableResult
    func handleMove(_ notation: String) -> Bool {
        guard trackable, !algTokens.isEmpty else { return false }
        lastMove = notation
        liveCube.apply(notation)
        progress = min(progress + 1, max(targetCount - 1, 0))

        let target = repStart.applying(algTokens)
        if liveCube.faceletsString == target.faceletsString {
            repStart = liveCube
            progress = 0
            status = "Rep complete — keep going"
            return true
        }

        status = "Listening…"
        return false
    }
}

// MARK: - Drill detail (full screen)

private struct DrillDetailView: View {
    enum SetPhase: Equatable { case idle, running, finished }

    let item: CFOPCase
    @ObservedObject var cube: QubeBluetoothManager
    let useSmartCube: Bool
    let hapticsEnabled: Bool
    let isFavorite: Bool
    let onToggleFavorite: () -> Void

    @StateObject private var matcher = AlgSequenceMatcher()
    @ObservedObject private var pbStore = DrillPBStore.shared
    @ObservedObject private var preferredStore = PreferredAlgStore.shared
    @State private var targetRepetitions = 5
    @State private var completedRepetitions = 0
    @State private var setPhase: SetPhase = .idle
    @State private var setStartedAt: Date?
    @State private var setElapsed: TimeInterval = 0
    @State private var setFinalTime: TimeInterval?
    @State private var lastSetWasPB = false
    @State private var ticker: AnyCancellable?
    @State private var copied = false

    private var selectedAlgIndex: Int {
        preferredStore.preferredIndex(for: item.id, presets: item.algorithms)
    }

    private var selectedAlg: String {
        preferredStore.preferredAlgorithm(for: item.id, presets: item.algorithms)
    }

    private var selectedTokens: [String] {
        Cube333.tokenize(selectedAlg)
    }

    private var cubeTrackingEnabled: Bool {
        useSmartCube
            && cube.connectedCube != nil
            && Cube333.canApplyAll(selectedTokens)
    }

    private var averagePerRep: TimeInterval? {
        guard let total = setFinalTime ?? (setPhase == .running ? setElapsed : nil),
              completedRepetitions > 0 else { return nil }
        return total / Double(completedRepetitions)
    }

    private var currentRepsPB: TimeInterval? {
        pbStore.pb(caseId: item.id, reps: targetRepetitions)
    }

    private var allCasePBs: [(reps: Int, time: TimeInterval)] {
        pbStore.allPBs(for: item.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard
                timedSetCard
                if cubeTrackingEnabled || (useSmartCube && setPhase != .idle) {
                    trackingCard
                }
                actionsCard
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(item.category)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .foregroundStyle(isFavorite ? Color.yellow : Color.primary)
                }
                .accessibilityLabel(isFavorite ? "Remove favorite" : "Favorite")
            }
        }
        .onAppear {
            matcher.configure(tokens: selectedTokens)
        }
        .onChange(of: preferredStore.indexByCaseId[item.id] ?? 0) { _, _ in
            matcher.configure(tokens: selectedTokens)
            if setPhase == .running { cancelSet() }
        }
        .onDisappear { stopTicker() }
        .onReceive(cube.movesReceived) { batch in
            guard cubeTrackingEnabled, setPhase == .running else { return }
            for move in batch.moves {
                if matcher.handleMove(move.notation) {
                    logRep(fromCube: true)
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                CaseIconView(facelets: item.preferredSetupFacelets, faceSide: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.title3.weight(.semibold))
                    Text(item.category)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if item.algorithms.count > 1 {
                        Text("\(item.algorithms.count) presets")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Preferred algorithm")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if item.algorithms.count > 1 {
                        Text("\(selectedAlgIndex + 1) of \(item.algorithms.count)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if item.algorithms.count > 1 {
                    Menu {
                        Section("Choose preset") {
                            ForEach(item.algorithms.indices, id: \.self) { index in
                                Button {
                                    preferredStore.setPreferredIndex(
                                        index,
                                        for: item.id,
                                        presets: item.algorithms
                                    )
                                    matcher.configure(tokens: Cube333.tokenize(item.algorithms[index]))
                                } label: {
                                    if index == selectedAlgIndex {
                                        Label("Preset \(index + 1)", systemImage: "checkmark")
                                    } else {
                                        Text("Preset \(index + 1)")
                                    }
                                }
                            }
                        }
                    } label: {
                        preferredAlgControl(showsMenu: true)
                    }
                    .disabled(setPhase == .running)
                    .accessibilityLabel("Preferred algorithm")
                    .accessibilityValue(selectedAlg)
                } else {
                    preferredAlgControl(showsMenu: false)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var timedSetCard: some View {
        VStack(spacing: 16) {
            Text("Timed set")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if setPhase == .idle {
                VStack(spacing: 14) {
                    Picker("Reps", selection: $targetRepetitions) {
                        Text("3").tag(3)
                        Text("5").tag(5)
                        Text("10").tag(10)
                        Text("25").tag(25)
                    }
                    .pickerStyle(.segmented)

                    if let pb = currentRepsPB {
                        HStack {
                            Text("PB (\(targetRepetitions) reps)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(formatSetTime(pb))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                        }
                    } else {
                        Text("No PB for \(targetRepetitions)-rep sets yet")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !allCasePBs.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your bests")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            ForEach(allCasePBs, id: \.reps) { entry in
                                HStack {
                                    Text("\(entry.reps) reps")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(formatSetTime(entry.time))
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(
                                            entry.reps == targetRepetitions ? Color.accentColor : Color.primary
                                        )
                                }
                            }
                        }
                        .padding(.top, 2)
                    }

                    Button(action: startSet) {
                        Text("Start set")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 10) {
                    Text(formatSetTime(setPhase == .finished ? (setFinalTime ?? setElapsed) : setElapsed))
                        .font(.system(size: 48, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(setPhase == .finished ? Color.accentColor : Color.primary)
                        .frame(maxWidth: .infinity)

                    if setPhase == .finished, lastSetWasPB {
                        Label("New personal best", systemImage: "trophy.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.yellow)
                    } else if setPhase == .running || setPhase == .finished, let pb = currentRepsPB {
                        Text("PB \(formatSetTime(pb))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    if cubeTrackingEnabled {
                        Text("\(completedRepetitions) / \(targetRepetitions)")
                            .font(.title3.monospacedDigit().weight(.semibold))
                            .foregroundStyle(setPhase == .finished ? Color.green : Color.secondary)
                        ProgressView(
                            value: Double(completedRepetitions),
                            total: Double(max(targetRepetitions, 1))
                        )
                        .tint(setPhase == .finished ? .green : Color.accentColor)
                    } else {
                        Text(setPhase == .finished
                             ? "Done · goal \(targetRepetitions) reps"
                             : "Goal \(targetRepetitions) reps")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(setPhase == .finished ? Color.green : Color.secondary)
                    }

                    if setPhase == .finished, cubeTrackingEnabled, let avg = averagePerRep {
                        Text("Avg \(formatSetTime(avg)) / rep")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if setPhase == .running {
                        Text(cubeTrackingEnabled
                             ? "Execute the alg on your cube"
                             : "Do your set, then stop")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                    }
                }

                if setPhase == .running {
                    if cubeTrackingEnabled {
                        Button("Cancel", role: .destructive, action: cancelSet)
                            .frame(maxWidth: .infinity)
                    } else {
                        Button(action: finishSet) {
                            Text("Stop timer")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Cancel", role: .destructive, action: cancelSet)
                            .frame(maxWidth: .infinity)
                    }
                } else if setPhase == .finished {
                    Button(action: startSet) {
                        Text("Again")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Change rep count", action: resetToIdle)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(cardBackground)
    }

    private var trackingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cube tracking")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            if cubeTrackingEnabled {
                CubeNetView(cube: matcher.liveCube, stickerSize: 9, gap: 1.1)
                    .frame(maxWidth: .infinity)
                    .animation(.easeInOut(duration: 0.08), value: matcher.liveCube.faceletsString)

                ProgressView(value: matcher.fraction)
                    .tint(Color.accentColor)

                HStack {
                    Text(matcher.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !matcher.lastMove.isEmpty {
                        Text(matcher.lastMove)
                            .font(.footnote.monospaced().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            } else if useSmartCube {
                Text(selectedTokens.allSatisfy({ Cube333.parse($0) != nil })
                     ? "Connect your smart cube for automatic rep detection."
                     : "This variant uses moves the model can’t track. Use Stop timer for a timed set.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var actionsCard: some View {
        VStack(spacing: 0) {
            Button {
                UIPasteboard.general.string = selectedAlg
                flashCopied()
            } label: {
                Label(copied ? "Copied" : "Copy algorithm", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground))
    }

    /// Roomier alg display: full monospaced text with breathing room; menu only for switching preset.
    private func preferredAlgControl(showsMenu: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                if showsMenu {
                    Text("Preset \(selectedAlgIndex + 1)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }

                Text(selectedAlg)
                    .font(.body.monospaced().weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if showsMenu {
                    Text("Tap to choose another preset")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsMenu {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    // MARK: Set control

    private func startSet() {
        stopTicker()
        completedRepetitions = 0
        setFinalTime = nil
        setElapsed = 0
        lastSetWasPB = false
        setStartedAt = Date()
        setPhase = .running
        matcher.configure(tokens: selectedTokens)
        matcher.beginSet(from: .solved)
        startTicker()
        if hapticsEnabled {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private func logRep(fromCube: Bool) {
        guard setPhase == .running else { return }
        completedRepetitions += 1
        if hapticsEnabled {
            UIImpactFeedbackGenerator(style: fromCube ? .medium : .light).impactOccurred()
        }
        if cubeTrackingEnabled, completedRepetitions >= targetRepetitions {
            finishSet()
        }
    }

    private func finishSet() {
        guard setPhase == .running else { return }
        stopTicker()
        if let started = setStartedAt {
            setElapsed = Date().timeIntervalSince(started)
        }
        setFinalTime = setElapsed
        if !cubeTrackingEnabled {
            completedRepetitions = targetRepetitions
        }
        // PB is per case + rep count (5-rep and 10-rep are separate).
        if let time = setFinalTime {
            lastSetWasPB = pbStore.record(caseId: item.id, reps: targetRepetitions, time: time)
        } else {
            lastSetWasPB = false
        }
        setPhase = .finished
        if hapticsEnabled {
            if lastSetWasPB {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.85)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private func cancelSet() {
        stopTicker()
        setPhase = .idle
        setStartedAt = nil
        setElapsed = 0
        setFinalTime = nil
        completedRepetitions = 0
        lastSetWasPB = false
        matcher.reset()
    }

    private func resetToIdle() { cancelSet() }

    private func startTicker() {
        stopTicker()
        ticker = Timer.publish(every: 0.01, on: .main, in: .common)
            .autoconnect()
            .sink { date in
                guard setPhase == .running, let started = setStartedAt else { return }
                setElapsed = date.timeIntervalSince(started)
            }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    private func formatSetTime(_ t: TimeInterval) -> String {
        if t < 60 { return String(format: "%.2f", t) }
        return String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }

    private func flashCopied() {
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}

#Preview {
    PracticeView(cube: QubeBluetoothManager())
}
