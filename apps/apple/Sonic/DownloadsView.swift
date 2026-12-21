import AppKit
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Downloads (a sidebar place): episodes kept on this Mac and the ones on
/// their way, newest request first, with how far each has come. A failed one
/// says why and can be tried again.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Download.requestedAt, order: .reverse) private var downloads: [Download]

    var body: some View {
        List {
            ForEach(downloads, id: \.rowID) { download in
                DownloadRow(download: download)
            }
        }
        .overlay {
            if downloads.isEmpty {
                ContentUnavailableView {
                    Label("No downloads", systemImage: SidebarItem.downloads.systemImage)
                } description: {
                    Text("Choose Download from any episode's menu to keep it on this Mac for listening offline.")
                }
            }
        }
        .navigationTitle("Downloads")
        .toolbar {
            ToolbarItem {
                Button("Show in Finder", systemImage: "folder") {
                    if let folder = model.library.downloadFolder {
                        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                    }
                }
                .help("Show the downloads folder in Finder")
            }
        }
    }
}

extension Download {
    /// The row's id in a list: the episode's key.
    var rowID: String { "\(showID)|\(episodeGuid)" }
}

/// One download: the episode, then where its download stands.
private struct DownloadRow: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Episode]
    let download: Download

    init(download: Download) {
        self.download = download
        _matches = Query(Episode.withKey(showID: download.showID, guid: download.episodeGuid))
    }

    var body: some View {
        let ref = download.ref
        HStack(spacing: 12) {
            if let episode = matches.first {
                Artwork(address: episode.imageURL ?? episode.show?.imageURL, title: episode.show?.title, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title ?? "Untitled episode")
                        .lineLimit(2)
                        // Separators start under the title, whatever the status line holds.
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    status
                }
            } else {
                Label("An episode no longer in your library", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if download.downloadState == .failed {
                Button("Try Again") { model.download(ref) }
            }
            if matches.first != nil { PlayButton(ref: ref) }
        }
        .padding(.vertical, 3)
        .contextMenu {
            if matches.first != nil {
                Button("Play", systemImage: "play") { model.play(ref) }
                Button("Open Episode", systemImage: "info.circle") { model.openEpisodePage(ref) }
                Divider()
            }
            Button(
                download.downloadState == .done ? "Remove Download" : "Cancel Download",
                systemImage: "trash", role: .destructive
            ) { model.removeDownload(ref) }
        }
    }

    @ViewBuilder private var status: some View {
        let progress = model.downloads.progress[download.ref]
        switch download.downloadState {
        case .done:
            Text(["Downloaded", Self.size(download.bytesDone)].compactMap(\.self).joined(separator: " · "))
                .font(.callout)
                .foregroundStyle(.secondary)
        case .failed:
            Label(download.error ?? "The download failed.", systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        case .queued, .downloading:
            if let fraction = progress?.fraction {
                ProgressView(value: fraction) {
                    Text("Downloading \(fraction.formatted(.percent.precision(.fractionLength(0))))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 320)
            } else {
                Text(progress == nil || download.downloadState == .queued ? "Waiting…" : "Downloading…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func size(_ bytes: Int64) -> String? {
        bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : nil
    }
}

/// Download, Cancel Download or Remove Download for an episode, as its
/// download stands: for menus.
struct DownloadMenuItems: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Download]
    let ref: EpisodeRef

    init(ref: EpisodeRef) {
        self.ref = ref
        _matches = Query(Download.withKey(showID: ref.showID, guid: ref.guid))
    }

    var body: some View {
        switch matches.first?.downloadState {
        case nil, .failed?:
            Button("Download", systemImage: "arrow.down.circle") { model.download(ref) }
        case .queued?, .downloading?:
            Button("Cancel Download", systemImage: "xmark.circle") { model.removeDownload(ref) }
        case .done?:
            Button("Remove Download", systemImage: "trash") { model.removeDownload(ref) }
        }
    }
}

/// The episode page's download button: Download, the progress, or Remove.
struct DownloadButton: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Download]
    let ref: EpisodeRef

    init(ref: EpisodeRef) {
        self.ref = ref
        _matches = Query(Download.withKey(showID: ref.showID, guid: ref.guid))
    }

    var body: some View {
        switch matches.first?.downloadState {
        case nil, .failed?:
            Button("Download", systemImage: "arrow.down.circle") { model.download(ref) }
                .help(matches.first?.error ?? "Keep this episode on this Mac")
        case .queued?, .downloading?:
            Button {
                model.removeDownload(ref)
            } label: {
                if let fraction = model.downloads.progress[ref]?.fraction {
                    Label(
                        "Downloading \(fraction.formatted(.percent.precision(.fractionLength(0))))",
                        systemImage: "xmark.circle")
                } else {
                    Label("Downloading…", systemImage: "xmark.circle")
                }
            }
            .help("Cancel the download")
        case .done?:
            Button("Remove Download", systemImage: "checkmark.circle.fill") { model.removeDownload(ref) }
                .help("Downloaded. Click to remove it from this Mac.")
        }
    }
}
