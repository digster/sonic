import SonicModel
import Testing

/// The same cases as the phone's `SecureAddressTest`.
@Suite("Secure addresses")
struct SecureAddressTests {
    static let addressCases = [
        ("http://media.example.com/a.mp3?x=1", "https://media.example.com/a.mp3?x=1"),
        ("HTTP://media.example.com", "https://media.example.com"),
        ("http://media.example.com:80/a.mp3", "https://media.example.com/a.mp3"),
        ("http://media.example.com:8000/a.mp3", "http://media.example.com:8000/a.mp3"),
        ("http://media.example.com/a:8000", "https://media.example.com/a:8000"),
        ("http://media.example.com?at=1:30", "https://media.example.com?at=1:30"),
        ("https://media.example.com/http://b", "https://media.example.com/http://b"),
        ("file:///music/a.mp3", "file:///music/a.mp3"),
        ("http://media.example.com:/a", "https://media.example.com:/a"),
        ("", ""),
    ]

    @Test("a plain address is asked for over https, unless it has a port of its own", arguments: addressCases)
    func address(_ address: String, _ expected: String) {
        #expect(SecureAddress.of(address) == expected)
    }
}
