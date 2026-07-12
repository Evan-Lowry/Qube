//
//  TimesView.swift
//  Qube
//

import SwiftUI

struct TimesView: View {
    @ObservedObject var history: SolveHistory

    @State private var searchText = ""
    @State private var sort: Sort = .newest
    @State private var filter: Filter = .all
    @State private var selected: SolveRecord?
    @State private var recentlyDeleted: SolveRecord?
    @State private var showingNewSession = false
    @State private var sessionToEdit: CubingSession?

    enum Sort: String, CaseIterable, Identifiable {
        case newest, oldest, fastest, slowest, fewestMoves, mostMoves
        var id: String { rawValue }

        var label: String {
            switch self {
            case .newest: return "Newest"
            case .oldest: return "Oldest"
            case .fastest: return "Fastest"
            case .slowest: return "Slowest"
            case .fewestMoves: return "Fewest moves"
            case .mostMoves: return "Most moves"
            }
        }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all, favorites, today
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
    }

    private var filtered: [SolveRecord] {
        var list = history.records
        switch filter {
        case .all: break
        case .favorites: list = list.filter(\.isFavorite)
        case .today: list = list.filter { Calendar.current.isDateInToday($0.date) }
        }
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.scrambleText.lowercased().contains(q)
                    || SolveTimeFormatter.string($0.duration).contains(q)
                    || $0.displayTimeString.lowercased().contains(q)
                    || "\($0.moveCount)".contains(q)
                    || $0.note.localizedCaseInsensitiveContains(q)
                    || ($0.penalty == .dnf && (q == "dnf" || q == "dn"))
                    || ($0.penalty == .plusTwo && (q == "+2" || q == "plus2" || q == "+ 2" || q == "plus"))
            }
        }
        switch sort {
        case .newest: return list.sorted { $0.date > $1.date }
        case .oldest: return list.sorted { $0.date < $1.date }
        case .fastest:
            return list.sorted {
                ($0.effectiveDuration ?? .infinity) < ($1.effectiveDuration ?? .infinity)
            }
        case .slowest:
            return list.sorted {
                ($0.effectiveDuration ?? -.infinity) > ($1.effectiveDuration ?? -.infinity)
            }
        case .fewestMoves: return list.sorted { $0.moveCount < $1.moveCount }
        case .mostMoves: return list.sorted { $0.moveCount > $1.moveCount }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if history.records.isEmpty {
                    ContentUnavailableView(
                        "No solves yet",
                        systemImage: "timer",
                        description: Text("Solves in “\(history.currentSessionDisplayTitle)” show up here.")
                    )
                } else {
                    List {
                        Section {
                            HStack {
                                summaryCell(title: "Best", value: SolveTimeFormatter.string(history.best))
                                Divider()
                                summaryCell(title: "Ao5", value: SolveTimeFormatter.string(history.averageOfFive))
                                Divider()
                                summaryCell(title: "Ao12", value: SolveTimeFormatter.string(history.averageOfTwelve))
                                Divider()
                                summaryCell(title: "Today", value: "\(history.solvesToday)")
                            }
                            .padding(.vertical, 4)
                        } header: {
                            Text(history.currentSessionDisplayTitle)
                        }

                        Section {
                            ForEach(filtered) { record in
                                Button {
                                    selected = record
                                } label: {
                                    SolveRow(
                                        record: liveRecord(for: record),
                                        isPB: record.id == history.personalBestRecord?.id
                                    )
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        delete(record)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        history.toggleFavorite(id: record.id)
                                    } label: {
                                        Label(record.isFavorite ? "Unfavorite" : "Favorite", systemImage: record.isFavorite ? "star.slash" : "star")
                                    }
                                    .tint(.accentColor)
                                }
                                .contextMenu {
                                    Button {
                                        history.toggleFavorite(id: record.id)
                                    } label: {
                                        Label(record.isFavorite ? "Remove favorite" : "Favorite", systemImage: record.isFavorite ? "star.slash" : "star")
                                    }
                                    Menu("Penalty") {
                                        Button {
                                            history.setPenalty(id: record.id, penalty: .none)
                                        } label: {
                                            Label("OK", systemImage: liveRecord(for: record).penalty == .none ? "checkmark" : "circle")
                                        }
                                        Button {
                                            history.setPenalty(id: record.id, penalty: .plusTwo)
                                        } label: {
                                            Label("+2", systemImage: liveRecord(for: record).penalty == .plusTwo ? "checkmark" : "plus.circle")
                                        }
                                        Button {
                                            history.setPenalty(id: record.id, penalty: .dnf)
                                        } label: {
                                            Label("DNF", systemImage: liveRecord(for: record).penalty == .dnf ? "checkmark" : "xmark.circle")
                                        }
                                    }
                                    Button {
                                        UIPasteboard.general.string = copyText(for: liveRecord(for: record))
                                    } label: {
                                        Label("Copy result", systemImage: "doc.on.doc")
                                    }
                                    Button(role: .destructive) {
                                        delete(record)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        } header: {
                            Text("\(filtered.count) solve\(filtered.count == 1 ? "" : "s")")
                        } footer: {
                            if filtered.isEmpty {
                                Text(filter == .favorites ? "Favorite a solve with a right swipe." : "No solves match this view.")
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Times")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Search times, notes, or scrambles")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SessionToolbarMenu(
                        history: history,
                        showSolveCounts: true,
                        onNewSession: { showingNewSession = true },
                        onEditSession: { sessionToEdit = $0 }
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Filter", selection: $filter) {
                            ForEach(Filter.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: filter == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("Filter times")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $sort) {
                            ForEach(Sort.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort times")
                }
            }
            .sheet(isPresented: $showingNewSession) {
                SessionEditorSheet(history: history, mode: .create)
                    .presentationDetents([.medium])
            }
            .sheet(item: $sessionToEdit) { session in
                SessionEditorSheet(history: history, mode: .edit(session))
                    .presentationDetents([.medium])
            }
            .sheet(item: $selected) { record in
                SolveDetailSheet(
                    record: history.records.first(where: { $0.id == record.id }) ?? record,
                    isPB: record.id == history.personalBestRecord?.id,
                    onToggleFavorite: { history.toggleFavorite(id: record.id) },
                    onSaveNote: { history.updateNote(id: record.id, note: $0) },
                    onSetPenalty: { history.setPenalty(id: record.id, penalty: $0) }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .safeAreaInset(edge: .bottom) {
                if let recentlyDeleted {
                    HStack(spacing: 12) {
                        Text("Solve deleted")
                            .font(.subheadline)
                        Spacer()
                        Button("Undo") {
                            history.restore(recentlyDeleted)
                            self.recentlyDeleted = nil
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: recentlyDeleted?.id)
        }
    }

    private func liveRecord(for record: SolveRecord) -> SolveRecord {
        history.records.first(where: { $0.id == record.id }) ?? record
    }

    private func delete(_ record: SolveRecord) {
        recentlyDeleted = record
        history.delete(ids: [record.id])
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if recentlyDeleted?.id == record.id { recentlyDeleted = nil }
        }
    }

    private func summaryCell(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func copyText(for record: SolveRecord) -> String {
        record.exportBlock
    }
}

private struct SolveRow: View {
    let record: SolveRecord
    let isPB: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if record.penalty == .dnf {
                    Text("DNF")
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(SolveTimeFormatter.string(record.duration))
                        .font(.title3.weight(.semibold).monospacedDigit())
                    if record.penalty == .plusTwo {
                        Text("+2")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                if isPB {
                    Text("PB")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(record.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(record.scrambleText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if !record.note.isEmpty {
                Text(record.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text("\(record.moveCount) moves · \(String(format: "%.1f", record.tps)) tps")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .overlay(alignment: .bottomTrailing) {
            if record.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Favorite")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

private struct SolveDetailSheet: View {
    let record: SolveRecord
    let isPB: Bool
    let onToggleFavorite: () -> Void
    let onSaveNote: (String) -> Void
    let onSetPenalty: (SolvePenalty) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var note: String
    @State private var isFavorite: Bool
    @State private var penalty: SolvePenalty
    @State private var didCopyExport = false

    init(
        record: SolveRecord,
        isPB: Bool,
        onToggleFavorite: @escaping () -> Void,
        onSaveNote: @escaping (String) -> Void,
        onSetPenalty: @escaping (SolvePenalty) -> Void
    ) {
        self.record = record
        self.isPB = isPB
        self.onToggleFavorite = onToggleFavorite
        self.onSaveNote = onSaveNote
        self.onSetPenalty = onSetPenalty
        _note = State(initialValue: record.note)
        _isFavorite = State(initialValue: record.isFavorite)
        _penalty = State(initialValue: record.penalty)
    }

    private var displayedTime: String {
        switch penalty {
        case .none:
            return SolveTimeFormatter.string(record.duration)
        case .plusTwo:
            return SolveTimeFormatter.string(record.duration + 2) + "+"
        case .dnf:
            return "DNF"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(displayedTime)
                            .font(.system(size: 40, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                        if penalty == .plusTwo {
                            Text("Raw \(SolveTimeFormatter.string(record.duration)) + 2")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if isPB && penalty != .dnf {
                            Text("Personal best")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(record.date.formatted(date: .complete, time: .shortened))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Penalty") {
                    Picker("Penalty", selection: $penalty) {
                        ForEach(SolvePenalty.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: penalty) { _, newValue in
                        onSetPenalty(newValue)
                    }
                }

                Section("Breakdown") {
                    LabeledContent("Moves", value: "\(record.moveCount)")
                    LabeledContent("TPS", value: String(format: "%.2f", record.tps))
                    LabeledContent(
                        "Seconds / move",
                        value: record.moveCount > 0
                            ? String(format: "%.3f", record.duration / Double(record.moveCount))
                            : "—"
                    )
                }

                Section("Scramble") {
                    Text(record.scrambleText)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = record.scrambleText
                    } label: {
                        Label("Copy scramble", systemImage: "doc.on.doc")
                    }
                }

                if record.hasSolutionMoves {
                    Section {
                        Text(record.solutionMovesText)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = record.solutionMovesText
                        } label: {
                            Label("Copy solution", systemImage: "doc.on.doc")
                        }
                    } header: {
                        Text("Solution")
                    } footer: {
                        Text("\(record.solutionMoves.count) recorded turns from the smart cube.")
                    }
                }

                Section("Note") {
                    TextField("Add a note", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                }

                Section("Export") {
                    Button {
                        UIPasteboard.general.string = exportText
                        didCopyExport = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            didCopyExport = false
                        }
                    } label: {
                        Label(
                            didCopyExport ? "Copied" : "Copy solve",
                            systemImage: didCopyExport ? "checkmark" : "doc.on.clipboard"
                        )
                    }
                    ShareLink(item: exportText) {
                        Label("Share solve", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle("Solve")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onToggleFavorite()
                        isFavorite.toggle()
                    } label: {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                    }
                    .accessibilityLabel(isFavorite ? "Remove favorite" : "Favorite")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        onSaveNote(note)
                        dismiss()
                    }
                }
            }
            .onDisappear { onSaveNote(note) }
        }
    }

    private var exportText: String {
        var record = record
        record.note = note
        record.penalty = penalty
        return record.exportBlock
    }
}
