/// Text helpers shared by SonicKit's modules (`package` access: the app does
/// not see them). "White space" here is Unicode's `White_Space` property, which
/// is what the shared fixtures mean by it; Foundation's `.whitespaces` set and
/// Python's `str.strip` each differ from it slightly.
extension String {
    /// The text without leading and trailing white space.
    package var trimmingWhitespace: String {
        String(unicodeScalars.trimmingWhitespace)
    }

    /// The text trimmed, with each run of white space made one space.
    package var collapsingWhitespace: String {
        var result = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in unicodeScalars.trimmingWhitespace {
            if scalar.properties.isWhitespace {
                pendingSpace = true
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.append(scalar)
        }
        return String(result)
    }

    /// Whether any scalar is white space.
    package var containsWhitespace: Bool {
        unicodeScalars.contains { $0.properties.isWhitespace }
    }

    /// Whether the string starts with `prefix`, ignoring the case of ASCII letters.
    package func hasPrefixIgnoringASCIICase(_ prefix: String) -> Bool {
        let head = utf8.prefix(prefix.utf8.count)
        guard head.count == prefix.utf8.count else { return false }
        return zip(head, prefix.utf8).allSatisfy { $0.asciiLowercased == $1.asciiLowercased }
    }
}

extension String.UnicodeScalarView {
    /// The scalars without leading and trailing white space.
    package var trimmingWhitespace: Substring.UnicodeScalarView {
        guard let start = firstIndex(where: { !$0.properties.isWhitespace }),
            let end = lastIndex(where: { !$0.properties.isWhitespace })
        else { return Substring.UnicodeScalarView() }
        return self[start...end]
    }
}

extension UInt8 {
    /// The byte with ASCII capitals made small; every other byte unchanged.
    package var asciiLowercased: UInt8 {
        (0x41...0x5A).contains(self) ? self + 0x20 : self
    }
}
