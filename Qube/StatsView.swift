//
//  StatsView.swift
//  Qube
//

import Charts
import SwiftUI

struct StatsView: View {
    @ObservedObject var history: SolveHistory

    @State private var chartWindow: ChartWindow = .recent20
    @State private var showingNewSession = false
    @State private var sessionToEdit: CubingSession?

    enum ChartWindow: String, CaseIterable, Identifiable {
        case recent20, recent50, all
        var id: String { rawValue }
        var label: String {
            switch self {
            case .recent20: return "20"
            case .recent50: return "50"
            case .all: return "All"
            }
        }

        func slice(_ records: [SolveRecord]) -> [SolveRecord] {
            switch self {
            case .recent20: return Array(records.prefix(20))
            case .recent50: return Array(records.prefix(50))
            case .all: return records
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if history.records.isEmpty {
                    ContentUnavailableView(
                        "No stats yet",
                        systemImage: "chart.bar.xaxis",
                        description: Text("Finish a timed solve in “\(history.currentSessionDisplayTitle)” to see averages.")
                    )
                } else {
                    List {
                        overviewSection
                        averagesSection
                        targetsSection
                        recentSection
                        distributionSection
                        breakdownSection
                        activitySection
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Stats")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SessionToolbarMenu(
                        history: history,
                        onNewSession: { showingNewSession = true },
                        onEditSession: { sessionToEdit = $0 }
                    )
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
        }
    }

    // MARK: - Sections

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(history.currentSessionDisplayTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    overviewMetric(title: "PB", value: SolveTimeFormatter.string(history.best))
                    Spacer(minLength: 6)
                    overviewMetric(title: "Median", value: SolveTimeFormatter.string(history.median))
                    Spacer(minLength: 6)
                    overviewMetric(title: "Ao5", value: SolveTimeFormatter.string(history.averageOfFive))
                    Spacer(minLength: 6)
                    overviewMetric(title: "Ao12", value: SolveTimeFormatter.string(history.averageOfTwelve))
                }
                Text("\(history.records.count) solves in session")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
    }

    private func overviewMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private var averagesSection: some View {
        Section("Averages") {
            LabeledContent("Mean", value: SolveTimeFormatter.string(history.average))
            LabeledContent("Median", value: SolveTimeFormatter.string(history.median))
            LabeledContent("Ao50", value: SolveTimeFormatter.string(history.averageOfFifty))
            LabeledContent("Ao100", value: SolveTimeFormatter.string(history.averageOfHundred))
            LabeledContent("Worst", value: SolveTimeFormatter.string(history.worst))
            LabeledContent(
                "σ (last 10)",
                value: history.recentConsistency.map { "±" + SolveTimeFormatter.compact($0) } ?? "—"
            )
        }
    }

    private var targetsSection: some View {
        Section {
            if let best = history.best {
                LabeledContent("Beat PB", value: "< \(SolveTimeFormatter.string(best))")
            }
            switch ao5ImproveTarget {
            case .needUnder(let threshold):
                LabeledContent("Improve Ao5", value: "< \(SolveTimeFormatter.string(threshold))")
            case .anyTime:
                LabeledContent("Improve Ao5", value: "Any time")
            case .building:
                LabeledContent("Ao5 window", value: "\(history.records.count)/5")
            case .unavailable:
                EmptyView()
            }
        } header: {
            Text("Next solve")
        }
    }

    private var recentSection: some View {
        Section {
            Picker("Window", selection: $chartWindow) {
                ForEach(ChartWindow.allCases) { window in
                    Text(window.label).tag(window)
                }
            }
            .pickerStyle(.segmented)

            let points = chartPoints
            if points.count >= 2 {
                Chart {
                    ForEach(points) { point in
                        AreaMark(
                            x: .value("Solve", point.index),
                            y: .value("Time", point.time)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    Color.accentColor.opacity(0.28),
                                    Color.accentColor.opacity(0.04),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Solve", point.index),
                            y: .value("Time", point.time)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Color.accentColor)

                        PointMark(
                            x: .value("Solve", point.index),
                            y: .value("Time", point.time)
                        )
                        .symbolSize(points.count > 40 ? 12 : 28)
                        .foregroundStyle(Color.accentColor)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(Color.secondary.opacity(0.22))
                        AxisValueLabel {
                            if let seconds = value.as(Double.self) {
                                Text(SolveTimeFormatter.compact(seconds))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 168)
                .padding(.top, 6)
                .padding(.bottom, 2)
            } else {
                Text("Need a few more solves for a chart.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Recent times")
        } footer: {
            Text("Effective times (+2 applied, DNFs omitted).")
        }
    }

    private var distributionSection: some View {
        Section {
            let buckets = history.durationBuckets
            let total = buckets.reduce(0) { $0 + $1.count }
            if total == 0 {
                Text("No timed solves to chart yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                        BarMark(
                            x: .value("Bin", index),
                            y: .value("Solves", bucket.count)
                        )
                        .foregroundStyle(Color.accentColor.gradient)
                        .cornerRadius(3)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: min(buckets.count, 6))) { value in
                        AxisValueLabel {
                            if let index = value.as(Int.self),
                               buckets.indices.contains(index) {
                                Text(buckets[index].label)
                                    .font(.system(size: 9, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(Color.secondary.opacity(0.22))
                        AxisValueLabel {
                            if let n = value.as(Int.self) {
                                Text("\(n)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 168)
                .padding(.top, 4)
                .padding(.bottom, 2)

                LabeledContent("Median", value: SolveTimeFormatter.string(history.median))
                if let peak = buckets.max(by: { $0.count < $1.count }), peak.count > 0 {
                    LabeledContent("Most common", value: "\(peak.label) · \(peak.count)")
                }
            }
        } header: {
            Text("Time distribution")
        } footer: {
            Text("Bins adapt to your session. Effective times only.")
        }
    }

    private struct ChartPoint: Identifiable {
        let id: UUID
        let index: Int
        let time: Double
    }

    private var chartPoints: [ChartPoint] {
        chartWindow
            .slice(history.records)
            .reversed()
            .enumerated()
            .compactMap { index, record in
                guard let t = record.effectiveDuration else { return nil }
                return ChartPoint(id: record.id, index: index, time: t)
            }
    }

    private var breakdownSection: some View {
        Section("Breakdown") {
            LabeledContent("Avg TPS", value: history.averageTPS.map { String(format: "%.2f", $0) } ?? "—")
            LabeledContent("Best TPS", value: history.bestTPS.map { String(format: "%.2f", $0) } ?? "—")
            LabeledContent("Avg moves", value: history.averageMoveCount.map { String(format: "%.1f", $0) } ?? "—")
            LabeledContent("Total time", value: formatDuration(history.totalSolveTime))
            if let mean = history.average, let best = history.best {
                LabeledContent("Mean − PB", value: SolveTimeFormatter.string(mean - best))
            }
        }
    }

    private var activitySection: some View {
        Section("Activity") {
            LabeledContent("Today", value: "\(history.solvesToday)")
            LabeledContent("This week", value: "\(history.solvesThisWeek)")
            LabeledContent(
                "Streak",
                value: "\(history.currentStreakDays) day\(history.currentStreakDays == 1 ? "" : "s")"
            )
            LabeledContent("Favorites", value: "\(history.favoriteCount)")
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s)s" }
        return "\(s)s"
    }

    // MARK: - Ao5 target

    private enum Ao5ImproveTarget {
        case needUnder(TimeInterval)
        case anyTime
        case building
        case unavailable
    }

    private var ao5ImproveTarget: Ao5ImproveTarget {
        let locked = Array(history.records.prefix(4).compactMap(\.effectiveDuration))
        guard locked.count == 4 else {
            return history.records.count >= 1 ? .building : .unavailable
        }
        guard let currentAo5 = history.averageOfFive else {
            return .building
        }

        func ao5(with candidate: TimeInterval) -> TimeInterval {
            let sorted = (locked + [candidate]).sorted()
            return (sorted[1] + sorted[2] + sorted[3]) / 3
        }

        let whenDropped: TimeInterval = {
            let s = locked.sorted()
            return (s[1] + s[2] + s[3]) / 3
        }()
        if whenDropped < currentAo5 { return .anyTime }
        guard ao5(with: 0) < currentAo5 else { return .unavailable }

        var lo = 0.0
        var hi = max(currentAo5 * 3, (locked.max() ?? 60) * 2, 60)
        for _ in 0..<48 {
            let mid = (lo + hi) / 2
            if ao5(with: mid) < currentAo5 {
                lo = mid
            } else {
                hi = mid
            }
        }
        return .needUnder(max(0.01, lo))
    }
}
