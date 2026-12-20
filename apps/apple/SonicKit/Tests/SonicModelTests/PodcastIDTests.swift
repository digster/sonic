import Foundation
import Testing

@testable import SonicModel

@Suite("Show ids")
struct PodcastIDTests {
    @Test("the podcast:guid specification's own examples")
    func specificationExamples() {
        #expect(
            PodcastID.of(feedURL: "https://mp3s.nashownotes.com/pc20rss.xml").value
                == "917393e3-1b1e-5cef-ace4-edaa54e1f810")
        #expect(PodcastID.of(feedURL: "podnews.net/rss").value == "9b024349-ccf0-5f69-a609-6b82873eab3c")
    }

    @Test("a UUID guid wins and is lowercased; anything else is ignored")
    func guid() {
        let guid = "  9B024349-CCF0-5F69-A609-6B82873EAB3C\n"
        #expect(
            PodcastID.of(feedURL: "https://x.example/feed", feedGuid: guid).value
                == "9b024349-ccf0-5f69-a609-6b82873eab3c")
        #expect(
            PodcastID.of(feedURL: "podnews.net/rss", feedGuid: "not-a-uuid").value
                == "9b024349-ccf0-5f69-a609-6b82873eab3c")
    }

    @Test("the seed drops whitespace, the scheme and trailing slashes only")
    func seed() {
        #expect(PodcastID.seed("  HTTPS://Example.com:8443/Feed?x=1//  ") == "Example.com:8443/Feed?x=1")
        #expect(PodcastID.seed("\u{00A0}https://www.example.com/") == "www.example.com")
        #expect(PodcastID.seed("feed://example.com/rss") == "example.com/rss")
    }

    @Test("UUIDv5 sets the version and variant bits")
    func uuid5() {
        let id = PodcastID.uuid5(namespace: PodcastID.namespace, name: "anything")
        let parts = id.split(separator: "-")
        #expect(parts.map(\.count) == [8, 4, 4, 4, 12])
        #expect(parts[2].first == "5")
        #expect("89ab".contains(parts[3].first!))
        #expect(id == id.lowercased())
    }
}
