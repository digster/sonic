import SonicDigest
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import SwiftUI

/// What Sonic made of an episode by listening to it, on the episode's page: the summary and
/// what is worth knowing, or the button that makes them, or how far it is.
struct SummarySection: View {
    @Environment(AppModel.self) private var model
    @Query private var records: [DigestRecord]
    let ref: EpisodeRef
    let hasAudio: Bool

    init(ref: EpisodeRef, hasAudio: Bool) {
        self.ref = ref
        self.hasAudio = hasAudio
        _records = Query(DigestRecord.withKey(ref))
    }

    var body: some View {
        if let stage = model.digests.stages[ref] {
            SummaryProgress(stage: stage) { model.digests.cancel(ref) }
        } else if let problem = model.digests.problems[ref] {
            HStack(spacing: 10) {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Try Again") { model.summarize(ref) }
            }
        } else if let digest = records.first?.digest {
            MadeSummary(digest: digest)
        } else if hasAudio {
            HStack(spacing: 10) {
                Button("Summarize", systemImage: "text.append") { model.summarize(ref) }
                    .controlSize(.large)
                    .help("Have this Mac listen to the episode")
                Text("A summary, chapters, a transcript and the ads, made on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// "Listening… 40%", with a way out.
private struct SummaryProgress: View {
    let stage: DigestMaker.Stage
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let part {
                ProgressView(value: part)
                    .frame(width: 160)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(title)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Cancel", action: cancel)
        }
        .accessibilityElement(children: .combine)
    }

    private var part: Double? {
        switch stage {
        case .waiting: nil
        case .fetching(let part), .listening(let part), .writing(let part): part
        }
    }

    private var title: String {
        let percent = part.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? ""
        return switch stage {
        case .waiting: "Waiting for its turn"
        case .fetching: "Fetching the episode… \(percent)"
        case .listening: "Listening… \(percent)"
        case .writing: "Writing it down… \(percent)"
        }
    }
}

/// Making it again and removing it are in the episode's menu, with its other actions.
private struct MadeSummary: View {
    let digest: EpisodeDigest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Summary")
                .font(.headline)
            if let summary = digest.summary {
                Text(summary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
            ForEach(Array(digest.points.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(point)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                }
            }
            Text(SummaryText.footnote(digest))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The words under a summary.
enum SummaryText {
    /// Where it comes from, that it can be wrong, and how much of the episode is ads.
    static func footnote(_ digest: EpisodeDigest) -> String {
        guard digest.summary != nil else {
            return "This Mac made a transcript. A summary needs Apple Intelligence."
        }
        let made = "Made on your Mac, and sometimes wrong."
        guard !digest.ads.isEmpty else { return "\(made) No ads found." }
        let seconds = digest.ads.reduce(0) { $0 + ($1.endMs - $1.startMs) / 1000 }
        let length = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
        return
            "\(made) \(digest.ads.count == 1 ? "1 ad break" : "\(digest.ads.count) ad breaks") found, \(length) in all."
    }
}

/// An episode's menu on its summary: make it, stop making it, or make it again and remove it.
struct SummaryMenuItems: View {
    @Environment(AppModel.self) private var model
    @Query private var records: [DigestRecord]
    let ref: EpisodeRef
    let hasAudio: Bool

    init(ref: EpisodeRef, hasAudio: Bool) {
        self.ref = ref
        self.hasAudio = hasAudio
        _records = Query(DigestRecord.withKey(ref))
    }

    var body: some View {
        if model.digests.stages[ref] != nil {
            Button("Stop Summarizing", systemImage: "xmark") { model.digests.cancel(ref) }
        } else if records.isEmpty {
            Button("Summarize", systemImage: "text.append") { model.summarize(ref) }
                .disabled(!hasAudio)
        } else {
            Button("Summarize Again", systemImage: "arrow.clockwise") { model.summarize(ref) }
                .disabled(!hasAudio)
            Button("Remove Summary", systemImage: "trash", role: .destructive) { model.removeDigest(ref) }
        }
    }
}

/// Skips the ads that were found: in the speed menu, the Controls menu and Settings.
struct SkipAdsToggle: View {
    let player: Player

    var body: some View {
        Toggle("Skip Ads", isOn: Binding(get: { player.settings.skipsAds }, set: { player.setSkipsAds($0) }))
    }
}

/// Where the ads are, under the scrubber: as wide as its track.
struct AdMarks: View {
    let ads: [EpisodeDigest.Ad]
    let duration: Double

    var body: some View {
        Canvas { context, size in
            for ad in ads {
                let start = Double(ad.startMs) / 1000 / duration * size.width
                let end = min(size.width, Double(ad.endMs) / 1000 / duration * size.width)
                context.fill(
                    Path(
                        roundedRect: CGRect(x: start, y: 0, width: max(2, end - start), height: size.height),
                        cornerRadius: 1),
                    with: .color(.orange))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

/// In an ad: a button past it. After one that Sonic skipped: a way back, for some seconds.
struct AdNotice: View {
    let player: Player

    var body: some View {
        if player.skippedAd != nil {
            Button("Ad skipped. Go back") { player.unskipAd() }
                .buttonStyle(.themedLink)
        } else if player.ad != nil {
            Button("Skip ad", systemImage: "forward.end.fill") { player.skipAd() }
                .buttonStyle(.themedLink)
        }
    }
}

/// Settings: what Sonic does by itself.
struct SummarySettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let digests = model.digests
        Section {
            SkipAdsToggle(player: model.player)
            Toggle(
                "Summarize downloads",
                isOn: Binding(
                    get: { digests.isAutomatic }, set: { value in Task { await digests.setAutomatic(value) } }))
        } footer: {
            Text(
                "This Mac can listen to an episode and write a transcript, a summary and chapters, and find the ads. Your phone gets them through Google Drive. Skipping works in episodes that were summarized."
            )
            .foregroundStyle(.secondary)
        }
    }
}
