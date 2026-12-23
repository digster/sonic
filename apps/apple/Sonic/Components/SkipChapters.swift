import SonicLibrary
import SonicModel
import SwiftUI

/// The chapter whose like the person wants skipped, while they choose the words.
struct SkipChapterRequest: Equatable {
    let showID: String
    /// The words that the show's chapters are skipped by already.
    let rules: [String]
    let title: String
}

extension AppModel {
    /// Asks by which words chapters like `title` are skipped.
    func askToSkip(chaptersLike title: String, of showID: String, rules: [String]) {
        skipChapterWords = title
        skipChapterRequest = SkipChapterRequest(showID: showID, rules: rules, title: title)
    }

    /// Changes which chapters a show skips, for the episode playing too.
    func setSkipChapters(of showID: String, _ rules: [String]) {
        let player = player
        listen("could not save the chapters to skip of \(showID)") {
            try await $0.setSkipChapters(of: showID, rules)
            await player.followShowSettings()
        }
    }
}

/// Has chapters like this one always skipped, or not any more.
struct SkipChapterButton: View {
    @Environment(AppModel.self) private var model
    let title: String
    let showID: String
    /// The words the show skips by.
    let rules: [String]

    var body: some View {
        let meant = rules.filter { ChapterSkips.matches($0, title: title) }
        if meant.isEmpty {
            Button("Always Skip Chapters Like This…", systemImage: "forward.end") {
                model.askToSkip(chaptersLike: title, of: showID, rules: rules)
            }
            .help("Skip chapters like “\(title)” in every episode of this show")
        } else {
            Button("Stop Skipping Chapters Like This", systemImage: "forward.end.fill") {
                model.setSkipChapters(of: showID, rules.filter { !meant.contains($0) })
            }
            .help("Skipped by: \(meant.joined(separator: ", "))")
        }
    }
}

/// The alert that asks for the words, over the window.
struct SkipChapterAlert: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.alert(
            "Skip Chapters Like This", isPresented: $model.isSkipChapterShown, presenting: model.skipChapterRequest
        ) { request in
            TextField("Words in the title", text: $model.skipChapterWords)
            Button("Always Skip") {
                guard let rule = ShowSettings.chapterRule(model.skipChapterWords) else { return }
                model.setSkipChapters(of: request.showID, request.rules + [rule])
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "In every episode of this show, chapters with these words in their title are skipped. "
                    + "Take out what changes from one episode to the next, such as a sponsor’s name.")
        }
    }
}

/// The words by which a show's chapters are skipped, each with a way to take it
/// out, and a field for more: a section of the show's settings.
struct SkipChaptersSection: View {
    @Binding var rules: [String]
    @State private var typed = ""

    var body: some View {
        Section {
            ForEach(rules, id: \.self) { rule in
                LabeledContent(rule) {
                    Button("Remove", systemImage: "minus.circle") { rules.removeAll { $0 == rule } }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Stop skipping “\(rule)”")
                }
            }
            LabeledContent("Skip chapters with") {
                HStack {
                    TextField("Words in the title", text: $typed, prompt: Text("Sponsors"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(ShowSettings.chapterRule(typed) == nil)
                }
                .frame(width: 220)
            }
        } footer: {
            Text("For episodes with chapters: one that has these words in its title is skipped.")
                .foregroundStyle(.secondary)
        }
    }

    private func add() {
        if let rule = ShowSettings.chapterRule(typed), !rules.contains(rule) { rules.append(rule) }
        typed = ""
    }
}
