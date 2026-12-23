/// What another app is handed when an episode is shared. The rules and their cases
/// are shared with the phone (fixtures/sharing); they say why its audio's address
/// is not part of it.
public struct SharedEpisode: Sendable, Equatable {
    /// "Title · Show · 12:34"; nil when neither name is known.
    public let text: String?
    /// The episode's page, else the show's.
    public let link: String?

    /// The episode, at `positionSec` when given; nil when nothing is known that could be shared.
    public init?(title: String?, show: String?, page: String?, showPage: String?, positionSec: Int64? = nil) {
        let moment = positionSec.flatMap { $0 > 0 ? $0 : nil }
        let names = [title, show].compactMap { $0?.trimmingWhitespace }.filter { !$0.isEmpty }
        text =
            names.isEmpty
            ? nil : (names + [moment.map(BookmarkedEpisode.moment)].compactMap(\.self)).joined(separator: " · ")
        let page = page.flatMap { Self.isWeb($0) ? $0 : nil }.map { page in
            guard let moment, !page.unicodeScalars.contains("#") else { return page }
            return "\(page)#t=\(moment)"
        }
        link = page ?? showPage.flatMap { Self.isWeb($0) ? $0 : nil }
        if text == nil, link == nil { return nil }
    }

    private static func isWeb(_ address: String) -> Bool {
        address.hasPrefixIgnoringASCIICase("https://") || address.hasPrefixIgnoringASCIICase("http://")
    }
}
