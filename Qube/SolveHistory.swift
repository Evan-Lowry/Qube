//
//  SolveHistory.swift
//  Qube
//

import Combine
import Foundation
import SwiftUI

// MARK: - Models

/// Puzzle / event tag for a session (what cube or format you’re practicing).
enum SessionPuzzle: String, Codable, CaseIterable, Identifiable {
    case threeByThree = "3x3"
    case twoByTwo = "2x2"
    case fourByFour = "4x4"
    case fiveByFive = "5x5"
    case threeOH = "3x3 OH"
    case threeBLD = "3x3 BLD"
    case multiBLD = "Multi BLD"
    case threeFMC = "3x3 FMC"
    case pyraminx = "Pyraminx"
    case skewb = "Skewb"
    case megaminx = "Megaminx"
    case square1 = "Square-1"
    case other = "Other"

    var id: String { rawValue }
    var label: String { rawValue }
}

struct CubingSession: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var puzzle: SessionPuzzle
    let createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        puzzle: SessionPuzzle = .threeByThree,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.puzzle = puzzle
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, puzzle, createdAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        puzzle = try values.decodeIfPresent(SessionPuzzle.self, forKey: .puzzle) ?? .threeByThree
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    var displayTitle: String {
        "\(name) · \(puzzle.label)"
    }
}

struct SolveRecord: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    let date: Date
    let duration: TimeInterval
    let moveCount: Int
    let scramble: [String]
    /// Smart-cube solution path (empty for manual solves or older records).
    let solutionMoves: [String]
    let sessionId: UUID
    var isFavorite: Bool
    var note: String
    var penalty: SolvePenalty

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        duration: TimeInterval,
        moveCount: Int,
        scramble: [String],
        solutionMoves: [String] = [],
        sessionId: UUID,
        isFavorite: Bool = false,
        note: String = "",
        penalty: SolvePenalty = .none
    ) {
        self.id = id
        self.date = date
        self.duration = duration
        self.moveCount = moveCount
        self.scramble = scramble
        self.solutionMoves = solutionMoves
        self.sessionId = sessionId
        self.isFavorite = isFavorite
        self.note = note
        self.penalty = penalty
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, duration, moveCount, scramble, solutionMoves, sessionId
        case isFavorite, note, penalty
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        date = try values.decode(Date.self, forKey: .date)
        duration = try values.decode(TimeInterval.self, forKey: .duration)
        moveCount = try values.decode(Int.self, forKey: .moveCount)
        scramble = try values.decode([String].self, forKey: .scramble)
        solutionMoves = try values.decodeIfPresent([String].self, forKey: .solutionMoves) ?? []
        // Pre-session saves land in the default session via SolveHistory.load migration.
        sessionId = try values.decodeIfPresent(UUID.self, forKey: .sessionId)
            ?? CubingSession.legacyDefaultID
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
        penalty = try values.decodeIfPresent(SolvePenalty.self, forKey: .penalty) ?? .none
    }

    /// Time used for ranking and averages. `nil` means DNF.
    var effectiveDuration: TimeInterval? {
        switch penalty {
        case .none: return duration
        case .plusTwo: return duration + 2
        case .dnf: return nil
        }
    }

    /// Formatted time with WCA-style penalty markers (`DNF`, `12.34+`).
    var displayTimeString: String {
        switch penalty {
        case .none: return SolveTimeFormatter.string(duration)
        case .plusTwo: return SolveTimeFormatter.string(duration + 2) + "+"
        case .dnf: return "DNF"
        }
    }

    var tps: Double {
        guard duration > 0 else { return 0 }
        return Double(moveCount) / duration
    }

    var scrambleText: String { scramble.joined(separator: " ") }
    var solutionMovesText: String { solutionMoves.joined(separator: " ") }
    var hasSolutionMoves: Bool { !solutionMoves.isEmpty }

    /// Single-solve export for paste / share.
    var exportBlock: String {
        var lines: [String] = [
            "Time: \(displayTimeString)",
            "Date: \(date.formatted(date: .abbreviated, time: .shortened))",
            "Moves: \(moveCount)  TPS: \(String(format: "%.2f", tps))",
            "Scramble: \(scrambleText)",
        ]
        if hasSolutionMoves {
            lines.append("Solution: \(solutionMovesText)")
        }
        if !note.isEmpty {
            lines.append("Note: \(note)")
        }
        return lines.joined(separator: "\n")
    }
}

extension CubingSession {
    /// Stable ID used when migrating v1 history without sessions.
    static let legacyDefaultID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    static func makeDefault() -> CubingSession {
        CubingSession(id: legacyDefaultID, name: "Default Session", puzzle: .threeByThree)
    }
}

enum SolvePenalty: String, Codable, CaseIterable, Identifiable {
    case none
    case plusTwo
    case dnf

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "OK"
        case .plusTwo: return "+2"
        case .dnf: return "DNF"
        }
    }
}

// MARK: - Store payload

private struct HistoryPayload: Codable {
    var sessions: [CubingSession]
    var currentSessionId: UUID
    var records: [SolveRecord]
}

// MARK: - History

@MainActor
final class SolveHistory: ObservableObject {
    /// Solves in the **current** session (newest first).
    @Published private(set) var records: [SolveRecord] = []
    @Published private(set) var sessions: [CubingSession] = []
    @Published private(set) var currentSessionId: UUID

    private var allRecords: [SolveRecord] = []
    private let defaults: UserDefaults
    private let storageKey = "solveHistory.v2"
    private let legacyKey = "solveHistory.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let fallback = CubingSession.makeDefault()
        self.currentSessionId = fallback.id
        self.sessions = [fallback]
        load()
    }

    var currentSession: CubingSession? {
        sessions.first { $0.id == currentSessionId }
    }

    var currentSessionName: String {
        currentSession?.name ?? "Default Session"
    }

    var currentSessionDisplayTitle: String {
        currentSession?.displayTitle ?? "Default Session · 3x3"
    }

    func solveCount(in sessionId: UUID) -> Int {
        allRecords.filter { $0.sessionId == sessionId }.count
    }

    // MARK: - Core aggregates (current session)

    var best: TimeInterval? { validDurations.min() }
    var worst: TimeInterval? { validDurations.max() }
    var average: TimeInterval? { mean(validDurations) }

    var median: TimeInterval? {
        let sorted = validDurations.sorted()
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    var averageOfFive: TimeInterval? { ao(5) }
    var averageOfTwelve: TimeInterval? { ao(12) }
    var averageOfFifty: TimeInterval? { ao(50) }
    var averageOfHundred: TimeInterval? { ao(100) }

    var averageMoveCount: Double? {
        guard !records.isEmpty else { return nil }
        return Double(records.reduce(0) { $0 + $1.moveCount }) / Double(records.count)
    }

    var averageTPS: Double? {
        mean(records.map(\.tps).filter { $0.isFinite && $0 > 0 })
    }

    var bestTPS: Double? {
        records.map(\.tps).filter { $0.isFinite && $0 > 0 }.max()
    }

    var totalSolveTime: TimeInterval {
        records.reduce(0) { $0 + $1.duration }
    }

    var totalMoves: Int {
        records.reduce(0) { $0 + $1.moveCount }
    }

    var solvesToday: Int {
        records.filter { Calendar.current.isDateInToday($0.date) }.count
    }

    var solvesThisWeek: Int {
        let cal = Calendar.current
        guard let week = cal.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        return records.filter { week.contains($0.date) }.count
    }

    var currentStreakDays: Int {
        let cal = Calendar.current
        let days = Set(records.map { cal.startOfDay(for: $0.date) })
        guard !days.isEmpty else { return 0 }

        var cursor = cal.startOfDay(for: Date())
        if !days.contains(cursor) {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
            guard days.contains(cursor) else { return 0 }
        }

        var streak = 0
        while days.contains(cursor) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    var personalBestRecord: SolveRecord? {
        records
            .filter { $0.effectiveDuration != nil }
            .min { ($0.effectiveDuration ?? .infinity) < ($1.effectiveDuration ?? .infinity) }
    }

    var mostRecentRecord: SolveRecord? { records.first }

    var favoriteCount: Int {
        records.lazy.filter(\.isFavorite).count
    }

    var recentAverageOfTen: TimeInterval? {
        mean(records.prefix(10).compactMap(\.effectiveDuration))
    }

    var recentConsistency: TimeInterval? {
        let values = records.prefix(10).compactMap(\.effectiveDuration)
        guard values.count >= 2, let average = mean(values) else { return nil }
        return sqrt(values.reduce(0) { $0 + pow($1 - average, 2) } / Double(values.count))
    }

    var recentTenImprovement: TimeInterval? {
        guard records.count >= 20 else { return nil }
        guard let recent = mean(records[0..<10].compactMap(\.effectiveDuration)),
              let previous = mean(records[10..<20].compactMap(\.effectiveDuration)) else { return nil }
        return recent - previous
    }

    var recentDelta: TimeInterval? {
        guard records.count >= 2 else { return nil }
        guard let latest = records[0].effectiveDuration,
              let previous = records[1].effectiveDuration else { return nil }
        return latest - previous
    }

    // MARK: - Distribution

    struct DurationBucket: Identifiable {
        let id: String
        let label: String
        let count: Int
    }

    /// Histogram of effective times with **dynamic, tight** bins based on this session’s spread.
    var durationBuckets: [DurationBucket] {
        let times = validDurations.sorted()
        guard !times.isEmpty else { return [] }

        // 5th–95th percentile so outliers don’t dominate.
        let lo = percentile(times, 0.05)
        let hi = max(percentile(times, 0.95), lo + 0.5)
        let span = max(hi - lo, 0.5)

        var width = span / 8
        let steps: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 2.5, 3, 5, 10]
        width = steps.first(where: { $0 >= width }) ?? max(width, 0.25)

        var start = (lo / width).rounded(.down) * width
        if let fastest = times.first, start > fastest {
            start = max(0, (fastest / width).rounded(.down) * width)
        }

        return Self.buildDurationBuckets(times: times, width: width, start: start)
    }

    private static func buildDurationBuckets(times: [Double], width: Double, start: Double) -> [DurationBucket] {
        guard let maxT = times.last else { return [] }
        var edge = start
        var buckets: [DurationBucket] = []
        var index = 0
        while index < 12 {
            let next = edge + width
            let remaining = times.filter { $0 >= edge }
            if remaining.isEmpty { break }

            let isLast = index == 11 || next > maxT
            if isLast {
                let label = "≥\(formatBucketEdge(edge, width: width))"
                buckets.append(DurationBucket(id: "\(index)-\(label)", label: label, count: remaining.count))
                break
            }

            let count = times.filter { $0 >= edge && $0 < next }.count
            let label = "\(formatBucketEdge(edge, width: width))–\(formatBucketEdge(next, width: width))"
            buckets.append(DurationBucket(id: "\(index)-\(label)", label: label, count: count))
            edge = next
            index += 1
        }

        while buckets.count > 3, buckets.first?.count == 0 {
            buckets.removeFirst()
        }
        while buckets.count > 3, buckets.last?.count == 0 {
            buckets.removeLast()
        }
        return buckets
    }

    private static func formatBucketEdge(_ value: Double, width: Double) -> String {
        if width < 1 {
            return String(format: "%.1f", value)
        }
        if abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }

    private func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let clamped = min(1, max(0, p))
        let idx = clamped * Double(sorted.count - 1)
        let lo = Int(idx.rounded(.down))
        let hi = min(lo + 1, sorted.count - 1)
        let t = idx - Double(lo)
        return sorted[lo] * (1 - t) + sorted[hi] * t
    }

    struct DayCount: Identifiable {
        let id: Date
        let date: Date
        let count: Int
        let best: TimeInterval?
    }

    var dailyActivity: [DayCount] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<14).reversed().compactMap { offset -> DayCount? in
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let dayRecords = records.filter { cal.isDate($0.date, inSameDayAs: day) }
            return DayCount(
                id: day,
                date: day,
                count: dayRecords.count,
                best: dayRecords.compactMap(\.effectiveDuration).min()
            )
        }
    }

    // MARK: - Sessions

    @discardableResult
    func createSession(named name: String, puzzle: SessionPuzzle = .threeByThree) -> CubingSession {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? nextSessionName() : trimmed
        let session = CubingSession(name: finalName, puzzle: puzzle)
        sessions.append(session)
        currentSessionId = session.id
        publishCurrentRecords()
        save()
        return session
    }

    func selectSession(id: UUID) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        currentSessionId = id
        publishCurrentRecords()
        save()
    }

    func renameSession(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].name = trimmed
        save()
        objectWillChange.send()
    }

    func setSessionPuzzle(id: UUID, puzzle: SessionPuzzle) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].puzzle = puzzle
        save()
        objectWillChange.send()
    }

    func updateSession(id: UUID, name: String, puzzle: SessionPuzzle) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].name = trimmed
        sessions[index].puzzle = puzzle
        save()
        objectWillChange.send()
    }

    /// Deletes a session and its solves. Keeps at least one session.
    @discardableResult
    func deleteSession(id: UUID) -> Bool {
        guard sessions.count > 1,
              sessions.contains(where: { $0.id == id }) else { return false }
        sessions.removeAll { $0.id == id }
        allRecords.removeAll { $0.sessionId == id }
        if currentSessionId == id {
            currentSessionId = sessions[0].id
        }
        publishCurrentRecords()
        save()
        return true
    }

    private func nextSessionName() -> String {
        let n = sessions.count + 1
        let candidate = "Session \(n)"
        if sessions.contains(where: { $0.name == candidate }) {
            return "Session \(n)"
        }
        return candidate
    }

    // MARK: - Mutations

    func add(
        duration: TimeInterval,
        moveCount: Int,
        scramble: [String],
        solutionMoves: [String] = []
    ) {
        guard duration.isFinite, duration >= 0 else { return }
        allRecords.insert(SolveRecord(
            duration: duration,
            moveCount: moveCount,
            scramble: scramble,
            solutionMoves: solutionMoves,
            sessionId: currentSessionId
        ), at: 0)
        publishCurrentRecords()
        save()
    }

    func delete(at offsets: IndexSet) {
        let ids = offsets.map { records[$0].id }
        delete(ids: ids)
    }

    func delete(ids: [UUID]) {
        allRecords.removeAll { ids.contains($0.id) }
        publishCurrentRecords()
        save()
    }

    @discardableResult
    func deleteLast() -> SolveRecord? {
        guard let first = records.first else { return nil }
        allRecords.removeAll { $0.id == first.id }
        publishCurrentRecords()
        save()
        return first
    }

    func restore(_ record: SolveRecord) {
        guard !allRecords.contains(where: { $0.id == record.id }) else { return }
        allRecords.append(record)
        allRecords.sort { $0.date > $1.date }
        if sessions.contains(where: { $0.id == record.sessionId }) {
            currentSessionId = record.sessionId
        }
        publishCurrentRecords()
        save()
    }

    func toggleFavorite(id: UUID) {
        guard let index = allRecords.firstIndex(where: { $0.id == id }) else { return }
        allRecords[index].isFavorite.toggle()
        publishCurrentRecords()
        save()
    }

    func updateNote(id: UUID, note: String) {
        guard let index = allRecords.firstIndex(where: { $0.id == id }) else { return }
        allRecords[index].note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        publishCurrentRecords()
        save()
    }

    func setPenalty(id: UUID, penalty: SolvePenalty) {
        guard let index = allRecords.firstIndex(where: { $0.id == id }) else { return }
        allRecords[index].penalty = penalty
        publishCurrentRecords()
        save()
    }

    func setPenaltyOnLatest(_ penalty: SolvePenalty) {
        guard let first = records.first,
              let index = allRecords.firstIndex(where: { $0.id == first.id }) else { return }
        allRecords[index].penalty = penalty
        publishCurrentRecords()
        save()
    }

    /// Toggle a penalty on the latest solve. Passing the active penalty clears to OK.
    @discardableResult
    func togglePenaltyOnLatest(_ penalty: SolvePenalty) -> SolvePenalty {
        guard penalty != .none,
              let first = records.first,
              let index = allRecords.firstIndex(where: { $0.id == first.id }) else {
            return .none
        }
        let next: SolvePenalty = allRecords[index].penalty == penalty ? .none : penalty
        allRecords[index].penalty = next
        publishCurrentRecords()
        save()
        return next
    }

    /// Clears solves in the current session only.
    func clear() {
        allRecords.removeAll { $0.sessionId == currentSessionId }
        publishCurrentRecords()
        save()
    }

    /// Deletes solves in the current session whose **raw** time is strictly under `threshold`.
    @discardableResult
    func deleteSolves(under threshold: TimeInterval) -> Int {
        guard threshold > 0 else { return 0 }
        return removeCurrentSessionSolves { $0.duration.isFinite && $0.duration < threshold }
    }

    /// Deletes solves in the current session whose **raw** time is strictly over `threshold`.
    @discardableResult
    func deleteSolves(over threshold: TimeInterval) -> Int {
        guard threshold > 0 else { return 0 }
        return removeCurrentSessionSolves { $0.duration.isFinite && $0.duration > threshold }
    }

    func countSolves(under threshold: TimeInterval) -> Int {
        guard threshold > 0 else { return 0 }
        return records.filter { $0.duration.isFinite && $0.duration < threshold }.count
    }

    func countSolves(over threshold: TimeInterval) -> Int {
        guard threshold > 0 else { return 0 }
        return records.filter { $0.duration.isFinite && $0.duration > threshold }.count
    }

    private func removeCurrentSessionSolves(where predicate: (SolveRecord) -> Bool) -> Int {
        let before = allRecords.count
        allRecords.removeAll { record in
            record.sessionId == currentSessionId && predicate(record)
        }
        let removed = before - allRecords.count
        if removed > 0 {
            publishCurrentRecords()
            save()
        }
        return removed
    }

    // MARK: - Helpers

    private var validDurations: [TimeInterval] {
        records.compactMap(\.effectiveDuration).filter { $0.isFinite && $0 > 0 }
    }

    private func ao(_ n: Int) -> TimeInterval? {
        let slice = Array(records.prefix(n))
        guard slice.count == n else { return nil }

        let numeric: [(TimeInterval, Bool)] = slice.map { record in
            if let t = record.effectiveDuration {
                return (t, false)
            }
            return (99_999, true)
        }
        let dnfCount = numeric.filter(\.1).count

        if n >= 5 {
            if dnfCount >= 2 { return nil }
            let sorted = numeric.map(\.0).sorted()
            let trimmed = Array(sorted.dropFirst().dropLast())
            return mean(trimmed)
        } else {
            if dnfCount > 0 { return nil }
            return mean(numeric.map(\.0))
        }
    }

    private func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    private func publishCurrentRecords() {
        records = allRecords
            .filter { $0.sessionId == currentSessionId }
            .sorted { $0.date > $1.date }
    }

    private func load() {
        if let data = defaults.data(forKey: storageKey),
           let payload = try? JSONDecoder().decode(HistoryPayload.self, from: data) {
            sessions = payload.sessions.isEmpty
                ? [CubingSession.makeDefault()]
                : payload.sessions.map { session in
                    // Rename legacy default.
                    if session.id == CubingSession.legacyDefaultID, session.name == "Session 1" {
                        var updated = session
                        updated.name = "Default Session"
                        return updated
                    }
                    return session
                }
            currentSessionId = sessions.contains(where: { $0.id == payload.currentSessionId })
                ? payload.currentSessionId
                : sessions[0].id
            allRecords = payload.records.sorted { $0.date > $1.date }
            publishCurrentRecords()
            save()
            return
        }

        // Migrate flat v1 list into Default Session.
        let main = CubingSession.makeDefault()
        sessions = [main]
        currentSessionId = main.id
        if let data = defaults.data(forKey: legacyKey),
           let decoded = try? JSONDecoder().decode([SolveRecord].self, from: data) {
            allRecords = decoded.map { record in
                SolveRecord(
                    id: record.id,
                    date: record.date,
                    duration: record.duration,
                    moveCount: record.moveCount,
                    scramble: record.scramble,
                    solutionMoves: record.solutionMoves,
                    sessionId: main.id,
                    isFavorite: record.isFavorite,
                    note: record.note,
                    penalty: record.penalty
                )
            }.sorted { $0.date > $1.date }
        }
        publishCurrentRecords()
        save()
    }

    private func save() {
        let payload = HistoryPayload(
            sessions: sessions,
            currentSessionId: currentSessionId,
            records: allRecords
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

enum SolveTimeFormatter {
    static func string(_ duration: TimeInterval?) -> String {
        guard let duration else { return "—" }
        if duration < 60 {
            return String(format: "%.2f", duration)
        }
        return String(
            format: "%d:%05.2f",
            Int(duration) / 60,
            duration.truncatingRemainder(dividingBy: 60)
        )
    }

    static func compact(_ duration: TimeInterval?) -> String {
        guard let duration else { return "—" }
        if duration < 60 {
            return String(format: "%.1f", duration)
        }
        return String(format: "%d:%04.1f", Int(duration) / 60, duration.truncatingRemainder(dividingBy: 60))
    }

    static func delta(_ value: TimeInterval?) -> String {
        guard let value else { return "—" }
        if abs(value) < 0.005 { return "0.00" }
        let sign = value > 0 ? "+" : "−"
        return sign + String(format: "%.2f", abs(value))
    }
}

// MARK: - Shared session toolbar (Timer / Times / Stats)

/// Top-leading session control: stack icon + “Name · Event”.
struct SessionToolbarMenu: View {
    @ObservedObject var history: SolveHistory
    var showSolveCounts: Bool = false
    var onNewSession: () -> Void
    var onEditSession: ((CubingSession) -> Void)? = nil

    var body: some View {
        Menu {
            ForEach(history.sessions) { cubingSession in
                Button {
                    history.selectSession(id: cubingSession.id)
                } label: {
                    let title = showSolveCounts
                        ? "\(cubingSession.displayTitle) (\(history.solveCount(in: cubingSession.id)))"
                        : cubingSession.displayTitle
                    if cubingSession.id == history.currentSessionId {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
            Divider()
            Button("New session…", systemImage: "plus", action: onNewSession)
            if let onEditSession, let current = history.currentSession {
                Button("Edit session…", systemImage: "pencil") {
                    onEditSession(current)
                }
            }
            if history.sessions.count > 1, let current = history.currentSession {
                Button("Delete session", systemImage: "trash", role: .destructive) {
                    _ = history.deleteSession(id: current.id)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.stack")
                Text(history.currentSession?.puzzle.label ?? "3x3")
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
        }
        .accessibilityLabel("Session \(history.currentSessionDisplayTitle)")
    }
}

// MARK: - Session editor

struct SessionEditorSheet: View {
    enum Mode {
        case create
        case edit(CubingSession)
    }

    @ObservedObject var history: SolveHistory
    let mode: Mode
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var puzzle: SessionPuzzle

    init(history: SolveHistory, mode: Mode) {
        self.history = history
        self.mode = mode
        switch mode {
        case .create:
            _name = State(initialValue: "")
            _puzzle = State(initialValue: .threeByThree)
        case .edit(let session):
            _name = State(initialValue: session.name)
            _puzzle = State(initialValue: session.puzzle)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                    Picker("Cube / event", selection: $puzzle) {
                        ForEach(SessionPuzzle.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                } footer: {
                    Text("Tag the session with the puzzle you practice so Times and Stats stay organized.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  && isEdit)
                }
            }
        }
    }

    private var title: String {
        switch mode {
        case .create: return "New session"
        case .edit: return "Edit session"
        }
    }

    private var isEdit: Bool {
        if case .edit = mode { return true }
        return false
    }

    private func save() {
        switch mode {
        case .create:
            _ = history.createSession(named: name, puzzle: puzzle)
        case .edit(let session):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            history.updateSession(
                id: session.id,
                name: trimmed.isEmpty ? session.name : trimmed,
                puzzle: puzzle
            )
        }
        dismiss()
    }
}
