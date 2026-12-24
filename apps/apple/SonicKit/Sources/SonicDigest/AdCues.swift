import Foundation

/// The words an ad cannot do without. A sponsor is paid for by listeners who go somewhere,
/// so an ad says where, or names itself a sponsor's. The model is asked only about what is
/// near such words, and nothing without them is ever taken for an ad.
///
/// Addresses are the same in every language; the rest is English.
enum AdCues {
    // Made once and never changed.
    private nonisolated(unsafe) static let email = #/\S+@\S+/#
    private nonisolated(unsafe) static let address =
        #/(?i)\b[\w\-]+(\.[\w\-]+)*\.(com|org|net|co|io|ai|app|tv|fm|ca|us|uk|au|ie|nz|in|de|at|ch|fr|es|it|nl|be|pt|br|mx|jp|kr|eu|shop|store|health)\b/#
    private nonisolated(unsafe) static let offer =
        #/(?i)\b((promo|offer|discount|coupon) code|use (the |our |my )?code|percent off|\d+ ?%? off|free trial|dot com)\b/#
    private nonisolated(unsafe) static let sponsor =
        #/(?i)\b(sponsor(s|ed|ing|ship)?|supported by|support (for|comes)|supporting (the|this|our) (show|podcast|episode)|brought to you by|terms (and conditions )?apply)\b/#

    /// Says where to go, or what one gets there.
    static func leadsSomewhere(_ text: String) -> Bool {
        let text = text.replacing(email, with: "")  // write to us: every show says so
        return text.contains(address) || text.contains(offer)
    }

    /// That, or says that somebody pays.
    static func isIn(_ text: String) -> Bool { leadsSomewhere(text) || text.contains(sponsor) }
}
