import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// History (a sidebar place): what was listened to, by day, on every device
/// that syncs, with the time spent on each episode; and, a click away, the stats
/// of it. It reads the latest stretches first; Show Earlier goes further back.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    /// How many stretches of listening are read at first, and with each Show Earlier.
    private static let page = 200
    @State private var limit = page

    var body: some View {
        @Bindable var model = model
        Group {
            if model.showsStats {
                StatsView()
            } else {
                HistoryDays(limit: limit) { limit += Self.page }
            }
        }
        .navigationTitle("History")
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show", selection: $model.showsStats) {
                Text("Days").tag(false)
                Text("Stats").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}

/// The days that the latest `limit` stretches fill. A view of its own, since a
/// query is fixed when its view is made.
private struct HistoryDays: View {
    @Environment(AppModel.self) private var model
    @Environment(\.calendar) private var calendar
    @Query private var entries: [HistoryEntry]
    private let limit: Int
    private let showEarlier: () -> Void

    init(limit: Int, showEarlier: @escaping () -> Void) {
        self.limit = limit
        self.showEarlier = showEarlier
        // One more than shown tells whether there is anything before them.
        _entries = Query(HistoryEntry.latest(limit + 1))
    }

    var body: some View {
        let more = entries.count > limit
        let stretches = entries.prefix(limit).map(\.stretch)
        let days = ListeningDay.days(of: stretches, calendar: calendar, more: more)
        WithEpisodes(HistoryRows.distinct(stretches.map(\.episode))) { episodes in
            List {
                ForEach(days) { day in
                    Section {
                        // The same episode is there on other days too, and `List` tells rows
                        // apart by id across its sections.
                        ForEach(HistoryRows.rows(of: day)) { row in
                            HeardRow(heard: row.heard, episode: episodes.summary(row.heard.episode))
                        }
                    } header: {
                        HStack {
                            Text(HistoryText.name(of: day.start, calendar: calendar))
                            Spacer()
                            Text(Formatting.duration(day.listenedSec) ?? "")
                                .monospacedDigit()
                        }
                    }
                }
                if more {
                    Button("Show Earlier", action: showEarlier)
                        .buttonStyle(.themedLink)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Nothing heard yet", systemImage: SidebarItem.history.systemImage)
                } description: {
                    Text("What you listen to appears here, by day.")
                }
            }
        }
    }
}

/// An episode heard on a day. A click opens it; one that nothing knows any more leads nowhere.
private struct HeardRow: View {
    let heard: HeardEpisode
    let episode: EpisodeSummary?

    var body: some View {
        let ref = heard.episode
        HStack(spacing: 12) {
            if let episode {
                NavigationLink(value: Route.episode(showID: ref.showID, guid: ref.guid)) {
                    KeyedEpisodeRow(ref: ref, episode: episode, note: note)
                }
                .contextMenu { EpisodeMenu(episode: episode) }
            } else {
                UnknownEpisodeLabel()
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var note: String { HistoryText.note(for: heard) }
}

/// The page's rows, with ids that hold across days.
enum HistoryRows {
    struct Row: Identifiable {
        let id: String
        let heard: HeardEpisode
    }

    static func rows(of day: ListeningDay) -> [Row] {
        day.episodes.map { Row(id: "\(day.start.timeIntervalSince1970)|\($0.episode)", heard: $0) }
    }

    /// Each episode once: they are looked up together, however often they were heard.
    static func distinct(_ refs: [EpisodeRef]) -> [EpisodeRef] {
        QueueOrder.distinct(refs)
    }
}

/// Words for the history page.
enum HistoryText {
    /// "Today", "Yesterday", "Monday 14 December", and the year when it is another one.
    static func name(of day: Date, calendar: Calendar, now: Date = Date(), locale: Locale = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(day, inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).day().month(.wide)
        if !calendar.isDate(day, equalTo: now, toGranularity: .year) { style = style.year() }
        return day.formatted(style)
    }

    /// "18:05 · 32 min · finished".
    static func note(for heard: HeardEpisode) -> String {
        let time = Instant(millisecondsSinceEpoch: heard.lastStartedAt).date.formatted(date: .omitted, time: .shortened)
        return [time, Formatting.duration(heard.listenedSec), heard.finished ? "finished" : nil]
            .compactMap(\.self).joined(separator: " · ")
    }
}
