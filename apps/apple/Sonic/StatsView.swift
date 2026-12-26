import Charts
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// How long was listened: in a week, a month or a year, or in all, on every
/// device that syncs, as bars and by show. The bar under the pointer says what it
/// stands for.
struct StatsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.calendar) private var calendar
    @Query private var entries: [HistoryEntry]
    @Query private var shows: [Show]
    // What is kept of episodes of shows not followed, for those shows' names.
    @Query private var items: [PlaylistItem]
    @Query private var saved: [SavedEpisode]
    @Query private var bookmarks: [Bookmark]
    @State private var period = StatsPeriod.week
    /// Which week, month or year: the one this moment is in.
    @State private var on = Date.now
    /// The start of the bar under the pointer.
    @State private var pointed: Date?

    var body: some View {
        let stats = ListeningStats(of: entries.map(\.stretch), period: period, on: on, calendar: calendar)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Picker("Period", selection: $period) {
                    ForEach(StatsPeriod.allCases, id: \.self) { Text(StatsText.title(of: $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity)
                summary(stats)
                // One bar would compare with nothing: the time above says it.
                if stats.bars.count > 1 {
                    StatsChart(bars: stats.bars, period: period, pointed: $pointed)
                        .frame(height: 200)
                }
                if !stats.shows.isEmpty { ranking(stats.shows) }
            }
            .frame(maxWidth: 760)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        // Nothing to cover it with: a page has no colour of its own when the window is translucent.
        .opacity(entries.isEmpty ? 0 : 1)
        .onChange(of: period) {
            on = .now
            pointed = nil
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Nothing heard yet", systemImage: "chart.bar")
                } description: {
                    Text("How long you listen appears here, by week, month and year, and by show.")
                }
            }
        }
    }

    /// The period with the way to others, then its time, or the pointed bar's, and
    /// how many episodes.
    private func summary(_ stats: ListeningStats) -> some View {
        let bar = stats.bars.first { $0.start == pointed }
        return HStack {
            step("Earlier", "chevron.left", by: -1)
                .disabled(!stats.hasEarlier)
            VStack(spacing: 2) {
                Text(
                    bar.map { StatsText.name(of: $0, in: period, calendar: calendar) }
                        ?? StatsText.name(of: stats, period, on: on, calendar: calendar)
                )
                .foregroundStyle(.secondary)
                Text(Formatting.duration(bar?.listenedSec ?? stats.listenedSec) ?? "Nothing heard")
                    .font(.largeTitle.weight(.semibold))
                Text(StatsText.count(stats))
                    .foregroundStyle(.secondary)
                    // It is about the whole period: a bar has none of its own.
                    .opacity(bar == nil ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            step("Later", "chevron.right", by: 1)
                .disabled(!hasLater(stats))
        }
    }

    private func step(_ title: LocalizedStringKey, _ image: String, by value: Int) -> some View {
        Button(title, systemImage: image) {
            on = calendar.date(byAdding: period.step, value: value, to: on) ?? on
            pointed = nil
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.title2)
        .help(title)
        .opacity(period == .all ? 0 : 1)
    }

    /// There is a later one once it has begun.
    private func hasLater(_ stats: ListeningStats) -> Bool {
        guard let start = stats.bars.first?.start,
            let next = calendar.date(byAdding: period.step, value: 1, to: start)
        else { return false }
        return next <= .now
    }

    private func ranking(_ times: [ListeningStats.ShowTime]) -> some View {
        let byID = Dictionary(shows.map { ($0.showID, $0) }) { first, _ in first }
        let most = Double(times.first?.listenedSec ?? 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Shows").font(.headline)
            ForEach(times, id: \.showID) { time in
                let show = byID[time.showID]
                Button {
                    model.open(.show(time.showID))
                } label: {
                    HStack(spacing: 12) {
                        Artwork(address: show?.imageURL, title: show?.title, size: ArtworkSize.sheetRow)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(show?.title ?? name(ofUnfollowed: time.showID) ?? "A show you no longer follow")
                                    .lineLimit(1)
                                Spacer(minLength: 12)
                                Text(Formatting.duration(time.listenedSec) ?? "")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            GeometryReader { room in
                                Capsule().fill(.tint)
                                    .frame(width: max(4, room.size.width * Double(time.listenedSec) / most))
                            }
                            .frame(height: 4)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .allowsHitTesting(show != nil)
            }
        }
    }

    /// From what a playlist, a saved entry or a bookmark keeps.
    private func name(ofUnfollowed showID: String) -> String? {
        items.lazy.filter { $0.showID == showID }.compactMap(\.cache.showTitle).first
            ?? saved.lazy.filter { $0.showID == showID }.compactMap(\.cache.showTitle).first
            ?? bookmarks.lazy.filter { $0.showID == showID }.compactMap(\.cache.showTitle).first
    }
}

/// A bar for each part of the period, in one colour; while the pointer is on one,
/// the others step back.
struct StatsChart: View {
    @Environment(\.calendar) private var calendar
    let bars: [ListeningStats.Bar]
    let period: StatsPeriod
    @Binding var pointed: Date?

    var body: some View {
        let step = Self.gridStep(bars.map(\.listenedSec).max() ?? 0)
        let most = bars.map(\.listenedSec).max() ?? 0
        let top = max(step, (most + step - 1) / step * step)
        // The parts are categories, not moments: each label sits under its own bar.
        Chart(Array(bars.enumerated()), id: \.offset) { index, bar in
            BarMark(
                x: .value("Date", String(index)), y: .value("Listened", bar.listenedSec), width: .ratio(0.7)
            )
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            .foregroundStyle(.tint)
            .opacity(pointed == nil || pointed == bar.start ? 1 : 0.35)
            .accessibilityLabel(StatsText.name(of: bar, in: period, calendar: calendar))
            .accessibilityValue(Formatting.duration(bar.listenedSec) ?? "Nothing heard")
        }
        .chartXScale(domain: bars.indices.map(String.init))
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(values: Array(stride(from: 0, through: top, by: Int(step)))) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let seconds = value.as(Int64.self), seconds > 0 { Text(Formatting.duration(seconds) ?? "") }
                }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let bar = value.as(String.self).flatMap(bar(at:)), isLabelled(bar.start) {
                        Text(label(bar.start))
                    }
                }
            }
        }
        .chartOverlay { chart in
            GeometryReader { room in
                // The whole column answers to the pointer: a short bar is hard to hit.
                Color.clear
                    .contentShape(.rect)
                    .onContinuousHover { phase in
                        guard case .active(let place) = phase, let plot = chart.plotFrame,
                            let index: String = chart.value(atX: place.x - room[plot].minX)
                        else { return pointed = nil }
                        pointed = bar(at: index)?.start
                    }
            }
        }
    }

    private func bar(at index: String) -> ListeningStats.Bar? {
        Int(index).flatMap { bars.indices.contains($0) ? bars[$0] : nil }
    }

    /// The time between two lines: a round one, of which up to three make the height.
    static func gridStep(_ most: Int64) -> Int64 {
        let rounds: [Int64] = [5, 10, 15, 30, 60, 120, 180, 300, 600, 1200, 1800, 3000, 6000]
        return (rounds.first { $0 * 60 * 3 >= most } ?? (most / 3 / 360_000 + 1) * 6000) * 60
    }

    /// A month's days are too many to name each.
    private func isLabelled(_ start: Date) -> Bool {
        period != .month || calendar.component(.day, from: start) % 7 == 1
    }

    private func label(_ start: Date) -> String {
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        style =
            switch period {
            case .week: style.weekday(.abbreviated)
            case .month: style.day()
            case .year: style.month(.abbreviated)
            case .all: style.year()
            }
        return start.formatted(style)
    }
}

extension StatsPeriod {
    /// How far one period is from the next.
    fileprivate var step: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year, .all: .year
        }
    }
}

/// Words for the stats.
enum StatsText {
    static func title(of period: StatsPeriod) -> LocalizedStringKey {
        switch period {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All Time"
        }
    }

    /// "20 – 26 Dec 2026", "December 2026", "2026", "All time".
    static func name(
        of stats: ListeningStats, _ period: StatsPeriod, on: Date, calendar: Calendar, locale: Locale = .current
    ) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        switch period {
        case .week:
            guard let first = stats.bars.first?.start, let last = stats.bars.last?.start else { return "" }
            let interval = Date.IntervalFormatStyle(
                locale: locale, calendar: calendar, timeZone: calendar.timeZone
            ).day().month(.abbreviated)
            return (first..<last).formatted(interval)
        case .month: return on.formatted(style.month(.wide).year())
        case .year: return on.formatted(style.year())
        case .all: return "All time"
        }
    }

    /// "Wednesday 23 December", "December 2026", "2026".
    static func name(
        of bar: ListeningStats.Bar, in period: StatsPeriod, calendar: Calendar, locale: Locale = .current
    ) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return switch period.unit {
        case .day: bar.start.formatted(style.weekday(.wide).day().month(.wide))
        case .month: bar.start.formatted(style.month(.wide).year())
        default: bar.start.formatted(style.year())
        }
    }

    /// "14 episodes · 9 finished".
    static func count(_ stats: ListeningStats) -> String {
        "\(PlaylistText.count(stats.episodes)) · \(stats.finished) finished"
    }
}
