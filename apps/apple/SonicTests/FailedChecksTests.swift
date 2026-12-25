import AppKit
import SonicLibrary
import SwiftData
import SwiftUI
import Testing

@testable import Sonic

/// What Settings says of shows that could not be checked.
@MainActor
@Suite("Shows that could not be checked")
struct FailedChecksTests {
    /// The sheet's height with so many of them.
    private func height(failed: Int) throws -> CGFloat {
        let model = AppModel.preview()
        let context = ModelContext(model.container)
        for number in 0..<failed {
            let show = Show(
                showID: "\(number)", feedURL: "https://e.com/\(number)", subscribedAt: 1, changedAt: 1)
            show.refreshError = "the server answered 500"
            context.insert(show)
        }
        try context.save()
        let sheet = NSHostingController(
            rootView: FailedChecksSheet().environment(model).modelContainer(model.container))
        return sheet.view.fittingSize.height
    }

    @Test("a reason is a sentence, whoever wrote it")
    func words() {
        #expect(FailedChecksText.sentence("the server answered 404") == "The server answered 404.")
        #expect(FailedChecksText.sentence("You’re offline.") == "You’re offline.")
        #expect(FailedChecksText.sentence("") == "The reason is not known.")
        #expect(FailedChecksText.count(1) == "1 show could not be checked")
        #expect(FailedChecksText.count(3) == "3 shows could not be checked")
    }

    @Test("the sheet grows with the shows in it, up to a height where they scroll")
    func height() throws {
        let (none, two, many) = (try height(failed: 0), try height(failed: 2), try height(failed: 60))
        #expect(none < two)
        #expect(two < many)
        #expect(many < 520)
    }

    @Test("Settings has a row for them only while there are any")
    func row() async throws {
        let model = AppModel.preview()
        func height() -> CGFloat {
            NSHostingController(
                rootView: SettingsPage(tab: .general).environment(model).modelContainer(model.container)
            ).view.fittingSize.height
        }
        let before = height()
        let context = ModelContext(model.container)
        let show = Show(showID: "s", feedURL: "https://e.com/s", subscribedAt: 1, changedAt: 1)
        show.refreshError = "the server answered 500"
        context.insert(show)
        try context.save()
        #expect(height() > before + 20)
        show.refreshError = nil
        try context.save()
        #expect(height() == before)
    }
}
