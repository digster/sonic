import SonicLibrary
import SwiftData
import Testing

@testable import Sonic

/// What the window keeps and does around folders; the rules are SonicKit's (`FolderTests`).
@MainActor
@Suite("Folders in the app")
struct FolderModelTests {
    @Test("the open folders come back as they were left")
    func openFolders() {
        var open = OpenFolders()
        open["True crime, and more"] = true
        open["News"] = true
        open["Science"] = true
        open["News"] = false
        let restored = OpenFolders(rawValue: open.rawValue)
        #expect(restored == open)
        #expect(restored["Science"] && restored["True crime, and more"] && !restored["News"])
        #expect(OpenFolders(rawValue: "") == OpenFolders())
    }

    @Test("editing a folder is another sheet than making one")
    func requests() {
        let model = AppModel.preview()
        model.askForNewFolder(adding: ["a"])
        let new = model.folderRequest
        model.askToEdit(folder: "News")
        #expect(new?.adding == ["a"] && new?.original == nil)
        #expect(model.folderRequest?.original == "News")
        #expect(new?.id != model.folderRequest?.id)
    }
}
