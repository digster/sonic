import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// The names of the folders that are open in the sidebar, kept between launches
/// as text: a folder's name holds no line break (`ShowFolder`).
struct OpenFolders: RawRepresentable, Equatable {
    private var names: Set<ExactString>

    init(rawValue: String = "") {
        names = Set(rawValue.split(separator: "\n").map { ExactString(String($0)) })
    }

    var rawValue: String { names.sorted().map(\.value).joined(separator: "\n") }

    subscript(name: String) -> Bool {
        get { names.contains(ExactString(name)) }
        set {
            if newValue {
                names.insert(ExactString(name))
            } else {
                names.remove(ExactString(name))
            }
        }
    }
}

/// A folder in the sidebar, which opens to its shows.
struct FolderSidebarGroup: View {
    @Environment(AppModel.self) private var model
    @AppStorage("openFolders") private var openFolders = OpenFolders()
    let folder: FolderOfShows

    var body: some View {
        DisclosureGroup(isExpanded: $openFolders[folder.name]) {
            ForEach(folder.shows) { show in
                ShowSidebarRow(show: show)
            }
        } label: {
            PicturedSidebarRow(name: folder.name, detail: showCount(folder.shows.count)) { picture }
                .contentShape(.rect)
                .onTapGesture { openFolders[folder.name].toggle() }
                .contextMenu {
                    Button("Edit Folder…", systemImage: "pencil") { model.askToEdit(folder: folder.name) }
                    Button("Remove Folder…", systemImage: "folder.badge.minus", role: .destructive) {
                        model.pendingFolderRemoval = folder.name
                    }
                }
        }
        // The folder is no place of its own: a click opens it, its shows are the places.
        .selectionDisabled()
    }

    /// As large as the shows' pictures it is listed among.
    private var picture: some View {
        RoundedRectangle(cornerRadius: Artwork.cornerRadius(for: ArtworkSize.sidebar))
            .fill(.quaternary)
            .overlay {
                Image(systemName: "folder")
                    .font(.system(size: ArtworkSize.sidebar * 0.42))
                    .foregroundStyle(.secondary)
            }
            .frame(width: ArtworkSize.sidebar, height: ArtworkSize.sidebar)
            .accessibilityHidden(true)
    }
}

/// A picture, a name and a grey line under it: the sidebar's shows and folders, which line
/// up like this wherever they are among each other.
private struct PicturedSidebarRow<Picture: View>: View {
    let name: String
    let detail: String?
    @ViewBuilder let picture: Picture

    var body: some View {
        // Not a `Label`: a sidebar gives its picture the narrow place of a symbol.
        HStack(spacing: 12) {
            picture
            // Both lines fit beside the picture, which alone makes the row's height.
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "1 show", "12 shows".
private func showCount(_ count: Int) -> String { count == 1 ? "1 show" : "\(count) shows" }

/// A followed show in the sidebar: its picture, its name, and who publishes it.
struct ShowSidebarRow: View {
    let show: Show

    var body: some View {
        PicturedSidebarRow(name: show.title ?? show.feedURL, detail: show.author) {
            Artwork(address: show.imageURL, title: show.title, size: ArtworkSize.sidebar)
        }
        .tag(SidebarSelection.show(show.showID))
        .selectionDisabled(false)
        .contextMenu {
            ShowActions(show: show)
        }
    }
}

/// Move to Folder, for a show's menu: every folder (a tick where it is), none,
/// then a new one that starts with it.
struct MoveToFolderMenu: View {
    @Environment(AppModel.self) private var model
    @Query private var shows: [Show]
    let show: Show

    var body: some View {
        let folders = ShelvedShows(shows).folders
        Menu("Move to Folder", systemImage: "folder") {
            ForEach(folders) { folder in
                Toggle(
                    folder.name,
                    isOn: Binding(
                        get: { show.folder.map { $0.exactlyEquals(folder.name) } ?? false },
                        set: { model.move(show.showID, toFolder: $0 ? folder.name : nil) }))
            }
            if !folders.isEmpty { Divider() }
            if show.folder != nil {
                Button("No Folder") { model.move(show.showID, toFolder: nil) }
            }
            Button("New Folder…", systemImage: "folder.badge.plus") { model.askForNewFolder(adding: [show.showID]) }
        }
    }
}

/// Makes a folder or changes one: its name, and which shows are in it. Both at
/// once, since a folder is only a name on its shows and an empty one is none.
struct FolderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var shows: [Show]
    @State private var name: String
    /// The ticked shows; nil until the library's have been read.
    @State private var members: Set<String>?
    @State private var filter = ""
    @FocusState private var isNameFocused: Bool
    private let request: FolderRequest

    init(request: FolderRequest) {
        self.request = request
        _name = State(initialValue: request.original ?? "")
    }

    var body: some View {
        let terms = SearchTerms(filter)
        let listed = Show.byTitle(shows).filter { terms.matches($0.title ?? $0.feedURL, $0.author) }
        VStack(alignment: .leading, spacing: 12) {
            Text(request.original == nil ? "New Folder" : "Edit Folder")
                .font(.title2.weight(.semibold))
            TextField("Name", text: $name, prompt: Text("Folder name"))
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit(save)
            TextField("Find a show", text: $filter, prompt: Text("Find a show"))
                .textFieldStyle(.roundedBorder)
            List(listed) { show in
                row(show)
            }
            .listStyle(.bordered)
            .frame(height: 280)
            HStack {
                Text(count)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            isNameFocused = true
            members = Set(shows.filter(isInFolder).map(\.showID)).union(request.adding)
        }
    }

    private func row(_ show: Show) -> some View {
        Toggle(
            isOn: Binding(
                get: { members?.contains(show.showID) ?? false },
                set: { isOn in
                    if isOn { members?.insert(show.showID) } else { members?.remove(show.showID) }
                })
        ) {
            HStack(spacing: 8) {
                Artwork(address: show.imageURL, title: show.title, size: ArtworkSize.tickRow)
                Text(show.title ?? show.feedURL)
                    .lineLimit(1)
                // Ticking a show that is in another folder moves it: say where it is.
                if let folder = show.folder, !isInFolder(show) {
                    Text("In \(folder)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .toggleStyle(.checkbox)
    }

    private func isInFolder(_ show: Show) -> Bool {
        guard let original = request.original, let folder = show.folder else { return false }
        return folder.exactlyEquals(original)
    }

    private var count: String {
        showCount(members?.count ?? 0)
    }

    private var canSave: Bool {
        ShowFolder.clean(name) != nil && members?.isEmpty == false
    }

    private func save() {
        guard canSave, let members else { return }
        model.saveFolder(request, name: name, members: members)
        dismiss()
    }
}
