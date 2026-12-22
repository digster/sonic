/// The names of the folders shows are kept in. A folder is no record of its
/// own, only a name its shows carry; the rule and its cases are shared with the
/// phone (fixtures/show-folders).
public enum ShowFolder {
    /// The contract's limit, in code points.
    public static let maxLength = 200

    /// `typed` as a folder's name, or nil when it is none: blank, or too long.
    public static func clean(_ typed: String) -> String? {
        let name = typed.collapsingWhitespace
        return (1...maxLength).contains(name.unicodeScalars.count) ? name : nil
    }

    /// The folder `typed` means: the one of `existing` it reads as, whatever its
    /// case and accents, else a new one by that name. Nil when it is no name.
    public static func named(_ typed: String, existing: some Sequence<String>) -> String? {
        guard let name = clean(typed) else { return nil }
        let exact = ExactString(name)
        let reading = SearchTerms.reading(name)
        var closest: ExactString?
        for folder in existing {
            let folder = ExactString(folder)
            if folder == exact { return name }
            guard !reading.isEmpty, SearchTerms.reading(folder.value).exactlyEquals(reading) else { continue }
            if closest.map({ folder < $0 }) ?? true { closest = folder }
        }
        return closest?.value ?? name
    }
}
