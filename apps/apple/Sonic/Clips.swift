import AppKit
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftUI

/// What the clip sheet is open for: the episode and the moment it was asked for at, not
/// "what is playing now", which may move on while the clip is chosen.
struct ClipRequest: Identifiable {
    let ref: EpisodeRef
    let title: String?
    let momentSec: Int64
    let durationSec: Int64?

    var id: EpisodeRef { ref }
}

extension AppModel {
    /// Opens the sheet for the moment that is playing.
    func clipThisMoment() {
        guard let episode = player.episode else { return }
        clipRequest = ClipRequest(
            ref: episode.ref, title: episode.title, momentSec: Int64(max(0, player.position)),
            durationSec: player.duration.map { Int64($0) } ?? episode.durationSec)
    }

    /// What the sheet cuts with.
    func clipEditor(for request: ClipRequest) -> ClipEditor {
        ClipEditor(momentSec: request.momentSec, durationSec: request.durationSec) {
            [library, clips] clip, onProgress in
            guard let episode = await library.playable(request.ref) else { throw ClipMaker.Failure.noAudio }
            return try await clips.make(clip, of: episode, onProgress: onProgress)
        }
    }
}

/// Chooses a stretch of the episode, lets it be heard, and shares or saves it as an audio file.
struct ClipSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editor: ClipEditor
    /// The file the system's share menu is open for.
    @State private var shared: URL?
    private let request: ClipRequest

    init(request: ClipRequest, editor: ClipEditor) {
        self.request = request
        _editor = State(initialValue: editor)
    }

    var body: some View {
        let clip = editor.clip
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share a Clip")
                    .font(.title2.weight(.semibold))
                Text(request.title ?? "Untitled episode")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(
                "\(BookmarkedEpisode.moment(clip.startSec)) – \(BookmarkedEpisode.moment(clip.endSec)) · \(clip.lengthSec) seconds"
            )
            .font(.title3)
            .monospacedDigit()
            ClipRangeBar(editor: editor)
            HStack {
                edge("Start", clip.startSec, move: editor.start)
                Spacer()
                edge("End", clip.endSec, move: editor.end)
            }
            status
            HStack {
                Button(
                    editor.isListening ? "Stop" : "Listen", systemImage: editor.isListening ? "stop.fill" : "play.fill"
                ) {
                    model.player.pause()
                    editor.listen()
                }
                .disabled(editor.isMaking)
                Spacer()
                // Always there: fetching a long episode can take a while.
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save…") { editor.use(save) }
                    .disabled(editor.isMaking)
                Button("Share…") { editor.use { shared = $0 } }
                    .keyboardShortcut(.defaultAction)
                    .background(SharingMenu(file: $shared))
                    .disabled(editor.isMaking)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onDisappear {
            editor.stop()
            Task { [clips = model.clips] in await clips.forget() }
        }
    }

    /// One line, always there, so the sheet does not change its height.
    private var status: some View {
        HStack(spacing: 8) {
            if editor.isMaking {
                if let fetched = editor.fetched, fetched < 1 {
                    ProgressView(value: fetched).frame(width: 120)
                    Text("Getting the episode…")
                } else {
                    ProgressView().controlSize(.small)
                    Text("Making the clip…")
                }
            } else if editor.hasFailed {
                Label("The clip could not be made. Check your connection.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Text("An audio file of up to 2 minutes.")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(height: 20)
    }

    private func edge(_ name: String, _ sec: Int64, move: @escaping (Int64) -> Void) -> some View {
        Stepper {
            HStack(spacing: 4) {
                Text(name).foregroundStyle(.secondary)
                Text(BookmarkedEpisode.moment(sec)).monospacedDigit()
            }
        } onIncrement: {
            move(sec + 1)
        } onDecrement: {
            move(sec - 1)
        }
        .accessibilityLabel(name)
        .accessibilityValue(BookmarkedEpisode.moment(sec))
    }

    private func save(_ file: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Audio]
        panel.nameFieldStringValue = file.lastPathComponent
        panel.begin { answer in
            guard answer == .OK, let place = panel.url else { return }
            do {
                // The panel has asked whether to replace what is there.
                if FileManager.default.fileExists(atPath: place.path) { try FileManager.default.removeItem(at: place) }
                try FileManager.default.copyItem(at: file, to: place)
                dismiss()
            } catch {
                SonicLog.player.error("could not save a clip: \(String(describing: error), privacy: .public)")
                model.notice = Notice(title: "The clip was not saved", message: error.localizedDescription)
            }
        }
    }
}

/// The part of the episode around the moment, with a handle at each end of the clip.
/// SwiftUI's own slider has one thumb. The steppers beside it do the same from the keyboard.
private struct ClipRangeBar: View {
    let editor: ClipEditor
    /// How far from its middle a handle was taken hold of.
    @State private var grip: CGFloat?

    private static let handle: CGFloat = 10

    var body: some View {
        GeometryReader { space in
            let width = space.size.width - Self.handle
            let (start, end) = (place(editor.clip.startSec, in: width), place(editor.clip.endSec, in: width))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(height: 6)
                Rectangle()
                    .fill(.tint)
                    .frame(width: max(0, end - start), height: 6)
                    .offset(x: start + Self.handle / 2)
                handle(at: start, in: width, move: editor.start)
                handle(at: end, in: width, move: editor.end)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 28)
        .coordinateSpace(.named("clip"))
        .accessibilityHidden(true)
    }

    private var length: CGFloat { CGFloat(max(1, editor.reach.upperBound - editor.reach.lowerBound)) }

    private func place(_ sec: Int64, in width: CGFloat) -> CGFloat {
        CGFloat(sec - editor.reach.lowerBound) / length * width
    }

    private func handle(at x: CGFloat, in width: CGFloat, move: @escaping (Int64) -> Void) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(.tint)
            .frame(width: Self.handle, height: 24)
            .overlay { Capsule().fill(.white.opacity(0.8)).frame(width: 2, height: 10) }
            .contentShape(.rect.inset(by: -6))
            .offset(x: x)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("clip"))
                    .onChanged { drag in
                        let hold = grip ?? drag.startLocation.x - x
                        grip = hold
                        let sec = (drag.location.x - hold) / max(width, 1) * length
                        move(editor.reach.lowerBound + Int64(sec.rounded()))
                    }
                    .onEnded { _ in grip = nil }
            )
            .pointerStyle(.columnResize)
    }
}

/// The system's share menu for a file that has only just been made, which `ShareLink` cannot wait for.
private struct SharingMenu: NSViewRepresentable {
    @Binding var file: URL?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard let file else { return }
        // Not while SwiftUI is laying out: the menu runs a loop of its own.
        Task { @MainActor in
            self.file = nil
            NSSharingServicePicker(items: [file]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
    }
}
