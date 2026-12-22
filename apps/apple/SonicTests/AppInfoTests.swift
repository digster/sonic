import AppKit
import Foundation
import Testing

@testable import Sonic

/// The app's own facts against the Drive contract in schema/, read in place.
@Suite("App info")
struct AppInfoTests {
    /// The `generatedBy` pattern from schema/common.schema.json, so the test follows the contract.
    private func generatedByPattern() throws -> String {
        var folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: folder.appendingPathComponent("schema/common.schema.json").path) {
            try #require(folder.path != "/", "the tests must run inside the repository")
            folder.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: folder.appendingPathComponent("schema/common.schema.json"))
        let schema = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let definitions = try #require(schema["$defs"] as? [String: Any])
        let generatedBy = try #require(definitions["generatedBy"] as? [String: Any])
        return try #require(generatedBy["pattern"] as? String)
    }

    @Test("generatedBy names the Mac app and passes the contract's pattern")
    func generatedBy() throws {
        #expect(AppInfo.generatedBy.hasPrefix("sonic-mac/"))
        var pattern = try generatedByPattern()
        // The contract's patterns match the whole string (ECMA-262); wholeMatch does that.
        if pattern.hasPrefix("^") { pattern.removeFirst() }
        if pattern.hasSuffix("$") { pattern.removeLast() }
        let regex = try Regex(pattern)
        #expect(try regex.wholeMatch(in: AppInfo.generatedBy) != nil, "\(AppInfo.generatedBy)")
    }

    @Test("the version comes from the bundle")
    func version() {
        #expect(AppInfo.version != "0.0.0")
    }

    /// Xcode builds an app without an icon and says nothing; Sonic shipped that way at first.
    @Test("the bundle has its icon, for Finder and the Dock")
    func icon() throws {
        let name = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") as? String)
        #expect(name == "AppIcon")
        #expect(Bundle.main.image(forResource: name) != nil)
    }
}
