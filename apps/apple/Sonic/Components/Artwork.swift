import ImageIO
import SonicModel
import SwiftUI

/// Loads show and episode artwork as thumbnails of the size they are drawn at.
///
/// Publishers serve covers of up to 3000 × 3000 pixels; decoding those whole for
/// a 40-point row would cost tens of megabytes each. ImageIO decodes straight to
/// the thumbnail size instead. Downloads go through a URL cache on disk (in the
/// app's Caches folder), decoded thumbnails stay in memory, and concurrent
/// requests for the same picture share one download.
actor ArtworkLoader {
    static let shared = ArtworkLoader()

    private let session: URLSession
    private let thumbnails = NSCache<NSString, CGImage>()
    private var inFlight: [String: Task<CGImage?, Never>] = [:]

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 16 << 20, diskCapacity: 256 << 20, directory: Self.cacheFolder)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
        thumbnails.totalCostLimit = 64 << 20
    }

    private static var cacheFolder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appending(path: "Artwork")
    }

    /// The picture at `address`, at most `pixels` on its longer side; nil when it
    /// cannot be had (no address, a network error, not an image).
    func image(at address: String, pixels: Int) async -> CGImage? {
        let key = "\(pixels)|\(address)"
        if let cached = thumbnails.object(forKey: key as NSString) { return cached }
        if let running = inFlight[key] { return await running.value }
        let task = Task { [session] in await Self.load(address, pixels: pixels, session: session) }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { thumbnails.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }

    private static func load(_ address: String, pixels: Int, session: URLSession) async -> CGImage? {
        guard let url = URL(toFetch: address), url.scheme == "https" || url.scheme == "http" else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
                return nil
            }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } catch {
            SonicLog.app.debug("artwork \(address, privacy: .public) not loaded: \(error.localizedDescription)")
            return nil
        }
    }
}

/// How large artwork is drawn, in points, by where it is: one place, so that lists look alike.
enum ArtworkSize {
    /// The top of a show's or an episode's page.
    static let page: CGFloat = 200
    /// An episode or a show in a list.
    static let row: CGFloat = 56
    /// The same with Settings' compact lists.
    static let compactRow: CGFloat = 36
    /// A show found in the directory, which people know by its picture first.
    static let result: CGFloat = 72
    /// A show or a folder in the sidebar, as large as in Spotify's.
    static let sidebar: CGFloat = 48
    /// A show to tick, in the folder sheet's short list.
    static let tickRow: CGFloat = 28
    /// A list in a sheet, or beside a tick box.
    static let sheetRow: CGFloat = 44
    /// The player along the bottom of the window.
    static let playerBar: CGFloat = 56
    /// The player in the menu bar.
    static let miniPlayer: CGFloat = 72
    /// Someone's portrait.
    static let person: CGFloat = 44
}

/// A show's or episode's artwork, square with rounded corners. Until (or unless)
/// the picture loads, the show's initials stand in on a quiet tint.
struct Artwork: View {
    let address: String?
    /// Whose initials to show in place of the picture.
    let title: String?
    var size: CGFloat

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
        .task(id: "\(address ?? "")|\(size)") {
            image = nil
            guard let address else { return }
            image = await ArtworkLoader.shared.image(at: address, pixels: Int((size * displayScale).rounded(.up)))
        }
    }

    /// In step with the size, but a cover as large as a page's stays a square.
    static func cornerRadius(for size: CGFloat) -> CGFloat { min(14, max(3, size * 0.12)) }
    private var cornerRadius: CGFloat { Self.cornerRadius(for: size) }

    private var placeholder: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                Text(Self.initials(of: title))
                    .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.5)
            }
    }

    /// "Copper Hour" → "CH": the first letters of the first two words.
    static func initials(of title: String?) -> String {
        let words = (title ?? "").split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }
}

#Preview {
    HStack {
        Artwork(address: nil, title: "Copper Hour", size: 80)
        Artwork(address: nil, title: "the slow lathe", size: 40)
    }
    .padding()
}
