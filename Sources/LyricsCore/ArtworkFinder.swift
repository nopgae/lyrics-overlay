import Foundation

/// Finds a high-resolution cover on the iTunes Search API, for players that only
/// hand over a thumbnail (YT Music.app reports 120 px artwork through Now Playing).
public enum ArtworkFinder {
    struct Item: Decodable {
        var trackName: String?
        var artistName: String?
        var trackTimeMillis: Double?
        var artworkUrl100: String?
    }
    private struct Response: Decodable { var results: [Item] }

    /// Pixel size asked of Apple's image CDN, which renders any size from the 100 px URL.
    static let size = 1000

    public static func hiResURL(title: String, artist: String, duration: TimeInterval,
                                session: URLSession = .shared) async -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        // The KR storefront returns no songs; US finds Korean and Japanese titles too.
        c.queryItems = [
            .init(name: "term", value: "\(TitleCleaner.artist(artist)) \(TitleCleaner.title(title))"),
            .init(name: "media", value: "music"), .init(name: "entity", value: "song"),
            .init(name: "limit", value: "10"), .init(name: "country", value: "US"),
        ]
        guard let url = c.url,
              let (data, _) = try? await session.data(from: url),
              let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return pick(r.results, title: title, artist: artist, duration: duration)
    }

    /// The store translates names (밤편지 → "Through the Night"), so titles often can't be
    /// compared: trust the search ranking and take the first song of the same length.
    /// Music videos run longer than the album cut, so failing that, take an exact
    /// title match by the same artist.
    static func pick(_ items: [Item], title: String, artist: String, duration: TimeInterval) -> URL? {
        let items = items.filter { $0.artworkUrl100 != nil }
        let byLength = duration <= 0 ? nil : items.first {
            guard let ms = $0.trackTimeMillis else { return false }
            return abs(ms / 1000 - duration) <= LyricsFetcher.durationTolerance
        }
        let wantTitle = TitleCleaner.title(title).lowercased()
        let wantArtist = TitleCleaner.artist(artist).lowercased()
        let byName = items.first {
            guard $0.trackName?.lowercased() == wantTitle, let a = $0.artistName?.lowercased() else { return false }
            return !wantArtist.isEmpty && (a.contains(wantArtist) || wantArtist.contains(a))
        }
        let hit = byLength ?? byName
        guard let small = hit?.artworkUrl100 else { return nil }
        return URL(string: small.replacingOccurrences(of: "100x100bb", with: "\(size)x\(size)bb"))
    }
}
