import SonicLibrary
import SonicModel

/// The folder sheet's job: a new folder, started with the shows in `adding`, or
/// another name and other shows for the one called `original`.
struct FolderRequest: Identifiable, Equatable {
    var original: String?
    var adding: Set<String> = []

    var id: String { original.map { "edit|\($0)" } ?? "new" }
}

/// Folders for shows: what the sidebar, a show's menu and the File menu ask for.
extension AppModel {
    /// Opens the sheet for a new folder, started with `shows`.
    func askForNewFolder(adding shows: Set<String> = []) {
        folderRequest = FolderRequest(adding: shows)
    }

    /// Opens the sheet with a folder's name and shows.
    func askToEdit(folder name: String) {
        folderRequest = FolderRequest(original: name)
    }

    /// Does what the folder sheet was opened for.
    func saveFolder(_ request: FolderRequest, name: String, members: Set<String>) {
        listen("could not save the folder \(name)") {
            try await $0.saveFolder(request.original, name: name, members: members)
        }
    }

    /// Puts a show in a folder, or takes it out of the one it is in (nil).
    func move(_ showID: String, toFolder name: String?) {
        listen("could not move \(showID)") { try await $0.move([showID], toFolder: name) }
    }

    /// Ends a folder. Its shows stay followed.
    func removeFolder(_ name: String) {
        pendingFolderRemoval = nil
        listen("could not remove the folder \(name)") { try await $0.removeFolder(name) }
    }
}
