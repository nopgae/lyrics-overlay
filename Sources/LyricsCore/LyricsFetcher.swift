import CryptoKit
import Foundation

public struct LyricsResult: Codable, Equatable, Sendable {
    public var lines: [LyricLine]
    public var source: String   // "LRCLIB" | "NetEase"
    public var synced: Bool     // false → timestamps are estimated from plain text
    /// Length of the track these lyrics were found for (nil in caches written before 1.1).
    public var duration: TimeInterval?
    /// NetEase's name for the song these came from (nil in caches written before 1.1.1).
    public var matchedTitle: String?

    public init(lines: [LyricLine], source: String, synced: Bool, duration: TimeInterval? = nil,
                matchedTitle: String? = nil) {
        self.lines = lines
        self.source = source
        self.synced = synced
        self.duration = duration
        self.matchedTitle = matchedTitle
    }

    /// Whether these lyrics belong to `q`'s recording: a radio edit and the album version share
    /// title and artist, and so the cache key, but not their timings.
    func fits(_ q: TrackQuery) -> Bool {
        duration.map { LyricsFetcher.durationOK($0, q.duration) } ?? true
    }
}

/// A query for one track. `duration` is in seconds (0 if unknown).
public struct TrackQuery: Hashable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval

    public init(title: String, artist: String, album: String = "", duration: TimeInterval = 0) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }

    var cacheKey: String { "\(title.lowercased())\u{1}\(artist.lowercased())" }
    var missKey: String { cacheKey + "\u{1}\(Int(duration.rounded()))" }
}

/// Fetches time-synced lyrics: LRCLIB (exact + search in parallel) first, NetEase as
/// fallback. Plain lyrics are used only when no provider has synced ones.
public actor LyricsFetcher {
    /// A search hit whose length differs from the playing track by more than this is a
    /// different recording (remix, live, radio edit) and is rejected.
    public static let durationTolerance: TimeInterval = 3

    struct TransientError: Error {}

    private let session: URLSession
    // shortcut: one entry per title+artist, so two lengths of a song take turns refetching; key by length if that matters.
    private var cache: [String: LyricsResult] = [:]
    /// Queries every provider answered "not found" for (worth remembering for the session).
    private var misses: Set<String> = []
    /// Found lyrics are also kept here across launches (misses are not: the
    /// databases grow, so a miss is re-checked next launch).
    private let cacheDirectory: URL?

    public init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        self.cacheDirectory = cacheDirectory
        if let cacheDirectory {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
        if let session {
            self.session = session
        } else {
            // Ephemeral: with the cookie NetEase sets, its search answers with random popular songs.
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 5
            config.httpAdditionalHeaders = ["User-Agent": "Lyrics Overlay (https://github.com/nopgae/lyrics-overlay)"]
            self.session = URLSession(configuration: config)
        }
    }

    public func forget(_ q: TrackQuery) {
        cache[q.cacheKey] = nil
        misses.remove(q.missKey)
        if let file = diskFile(q) { try? FileManager.default.removeItem(at: file) }
    }

    public func search(_ q: TrackQuery) async -> LyricsResult? {
        if let hit = cache[q.cacheKey], hit.fits(q) { return hit }
        if misses.contains(q.missKey) { return nil }
        var stale: LyricsResult?
        if let file = diskFile(q), let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(LyricsResult.self, from: data), saved.fits(q),
           // Before 1.1.1 a NetEase hit was any song of the right length: fetch those again.
           saved.source != "NetEase" || saved.matchedTitle != nil {
            if saved.synced {
                cache[q.cacheKey] = saved
                return saved
            }
            // Unsynced (YouTube Music's page, LRCLIB plain text): look for synced ones once a launch.
            stale = saved
        }

        var hadError = false
        var plain: [String]?

        var queries = [(q.title, TitleCleaner.artist(q.artist))]
        let cleaned = (TitleCleaner.title(q.title), TitleCleaner.artist(q.artist))
        if cleaned != queries[0] { queries.append(cleaned) }
        if let split = TitleCleaner.splitArtist(q.title), !queries.contains(where: { $0 == (split.title, split.artist) }) {
            queries.append((split.title, split.artist))
        }

        for (title, artist) in queries {
            do {
                let (synced, p) = try await searchLRCLIB(title: title, artist: artist, album: q.album, duration: q.duration)
                if let synced { return remember(q, LyricsResult(lines: synced, source: "LRCLIB", synced: true)) }
                plain = plain ?? p
            } catch { hadError = true }
        }
        // LRCLIB marks some songs as instrumental (no lyrics) under their plain title while uploads
        // titled "… (feat. X)" or "Artist - Title" have them; free-text search finds those.
        do {
            if let (synced, name) = try await lrclibFreeText(title: cleaned.0, artist: cleaned.1, duration: q.duration) {
                return remember(q, LyricsResult(lines: synced, source: "LRCLIB", synced: true, matchedTitle: name))
            }
        } catch { hadError = true }
        for (title, artist) in queries {
            do {
                if let r = try await searchNetEase(title: title, artist: artist, duration: q.duration) {
                    return remember(q, r)
                }
            } catch { hadError = true }
        }
        if let plain {
            return remember(q, LyricsResult(lines: Self.estimateTiming(plain, duration: q.duration), source: "LRCLIB", synced: false))
        }
        if let stale {
            cache[q.cacheKey] = stale
            return stale
        }
        // A network blip must not hide lyrics for the rest of the session.
        if !hadError { misses.insert(q.missKey) }
        return nil
    }

    /// Saves lyrics found elsewhere (the YouTube Music page) so later searches return them.
    public func store(_ q: TrackQuery, _ r: LyricsResult) { _ = remember(q, r) }

    private func remember(_ q: TrackQuery, _ r: LyricsResult) -> LyricsResult {
        var r = r
        if r.duration == nil, q.duration > 0 { r.duration = q.duration }
        cache[q.cacheKey] = r
        if let file = diskFile(q), let data = try? JSONEncoder().encode(r) {
            try? data.write(to: file, options: .atomic)
        }
        return r
    }

    private func diskFile(_ q: TrackQuery) -> URL? {
        guard let cacheDirectory else { return nil }
        let hash = SHA256.hash(data: Data(q.cacheKey.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(hash + ".json")
    }

    public static func estimateTiming(_ plain: [String], duration: TimeInterval) -> [LyricLine] {
        let step = duration > 0 ? duration / Double(plain.count + 1) : 3
        return plain.enumerated().map { LyricLine(time: (Double($0.offset) + 0.5) * step, text: $0.element) }
    }

    /// The exact match wins, unless it is a romanization: LRCLIB often has both the Hangul/Kana/CJK
    /// original and a Latin transliteration of the same song, so when most candidates are in the
    /// original script, use one of those instead of a Latin exact match.
    static func pickSynced(exact: [LyricLine]?, candidates: [[LyricLine]]) -> [LyricLine]? {
        let cjk = candidates.filter(isCJK)
        if exact.map(isCJK) != true, cjk.count * 2 > candidates.count { return cjk[0] }
        return exact ?? candidates.first
    }

    static func isCJK(_ lines: [LyricLine]) -> Bool {
        lines.contains { $0.text.unicodeScalars.contains { s in
            (0x1100...0x11FF).contains(s.value) || (0x3040...0x30FF).contains(s.value)
                || (0x3130...0x318F).contains(s.value) || (0x4E00...0x9FFF).contains(s.value)
                || (0xAC00...0xD7AF).contains(s.value)
        } }
    }

    static func durationOK(_ candidate: TimeInterval, _ duration: TimeInterval) -> Bool {
        duration <= 0 || candidate <= 0 || abs(candidate - duration) <= durationTolerance
    }

    // MARK: - LRCLIB

    struct LRCLIBItem: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var syncedLyrics: String?
        var plainLyrics: String?
    }

    /// Returns (synced lines, plain lines). Throws only if both endpoints failed transiently.
    private func searchLRCLIB(title: String, artist: String, album: String, duration: TimeInterval)
        async throws -> ([LyricLine]?, [String]?)
    {
        async let exact = lrclibExact(title: title, artist: artist, album: album, duration: duration)
        async let search = lrclibSearch(title: title, artist: artist, duration: duration)
        var errors = 0
        var plain: [String]?
        var exactSynced: [LyricLine]?
        if case .success(let (synced, p)) = await exact {
            plain = p
            exactSynced = synced
        } else { errors += 1 }
        var candidates: [[LyricLine]] = []
        if case .success(let list) = await search { candidates = list } else { errors += 1 }
        if let best = Self.pickSynced(exact: exactSynced, candidates: candidates) { return (best, plain) }
        if errors == 2 { throw TransientError() }
        return (nil, plain)
    }

    private func lrclibExact(title: String, artist: String, album: String, duration: TimeInterval)
        async -> Result<([LyricLine]?, [String]?), Error>
    {
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration)))) }
        do {
            guard let data = try await get(lrclib("/api/get", items)),
                  let item = try? JSONDecoder().decode(LRCLIBItem.self, from: data) else {
                return .success((nil, nil))
            }
            let synced = LRCParser.parse(item.syncedLyrics ?? "")
            let plain = (item.plainLyrics ?? "").components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return .success((synced.isEmpty ? nil : synced, plain.isEmpty ? nil : plain))
        } catch {
            return .failure(error)
        }
    }

    /// All synced candidates whose duration matches, in LRCLIB's order.
    private func lrclibSearch(title: String, artist: String, duration: TimeInterval)
        async -> Result<[[LyricLine]], Error>
    {
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        do {
            guard let data = try await get(lrclib("/api/search", items)),
                  let list = try? JSONDecoder().decode([LRCLIBItem].self, from: data) else {
                return .success([])
            }
            return .success(list.filter { Self.durationOK($0.duration ?? 0, duration) }
                .map { LRCParser.parse($0.syncedLyrics ?? "") }
                .filter { !$0.isEmpty })
        } catch {
            return .failure(error)
        }
    }

    /// One `q=` search; the hit must pass the same title/artist check as NetEase's.
    private func lrclibFreeText(title: String, artist: String, duration: TimeInterval)
        async throws -> ([LyricLine], String?)?
    {
        guard let data = try await get(lrclib("/api/search", [URLQueryItem(name: "q", value: "\(title) \(artist)")])),
              let list = try? JSONDecoder().decode([LRCLIBItem].self, from: data) else { return nil }
        let withLyrics = list.filter { !LRCParser.parse($0.syncedLyrics ?? "").isEmpty }
        guard let hit = Self.pickMatch(withLyrics, title: title, artist: artist, duration: duration,
                                       names: { [$0.trackName ?? ""] }, artists: { [$0.artistName ?? ""] },
                                       seconds: { $0.duration ?? 0 }) else { return nil }
        return (LRCParser.parse(hit.syncedLyrics ?? ""), hit.trackName)
    }

    private func lrclib(_ path: String, _ items: [URLQueryItem]) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = "lrclib.net"
        c.path = path
        c.queryItems = items
        return c.url!
    }

    // MARK: - NetEase

    private static let netEaseHeaders = [
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
        "Referer": "https://music.163.com/",
    ]
    // Credit lines NetEase embeds at the top of LRC files
    private static let netEaseMeta = ["作词", "作曲", "编曲", "制作", "出品", "录音", "混音", "母带"]

    struct NetEaseSearch: Decodable {
        struct Result: Decodable { var songs: [Song]? }
        struct Artist: Decodable { var name: String }
        struct Song: Decodable {
            var id: Int
            var name: String?
            var alias: [String]?
            var transNames: [String]?
            var artists: [Artist]?
            var duration: Double?  // ms
        }
        var result: Result?
    }
    private struct NetEaseLyric: Decodable {
        struct Lrc: Decodable { var lyric: String? }
        var lrc: Lrc?
    }

    private func searchNetEase(title: String, artist: String, duration: TimeInterval) async throws -> LyricsResult? {
        var req = URLRequest(url: URL(string: "https://music.163.com/api/search/get")!)
        req.httpMethod = "POST"
        Self.netEaseHeaders.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "s", value: "\(title) \(artist)".trimmingCharacters(in: .whitespaces)),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        req.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        guard let data = try await send(req),
              let found = try? JSONDecoder().decode(NetEaseSearch.self, from: data),
              let song = Self.pickNetEase(found.result?.songs ?? [], title: title, artist: artist, duration: duration)
        else { return nil }

        var lyricReq = URLRequest(url: URL(string: "https://music.163.com/api/song/lyric?id=\(song.id)&lv=1")!)
        Self.netEaseHeaders.forEach { lyricReq.setValue($0.value, forHTTPHeaderField: $0.key) }
        guard let lyricData = try await send(lyricReq),
              let lyric = try? JSONDecoder().decode(NetEaseLyric.self, from: lyricData) else { return nil }
        let lines = LRCParser.parse(lyric.lrc?.lyric ?? "")
            .filter { line in !Self.netEaseMeta.contains { line.text.hasPrefix($0) } }
        return lines.isEmpty ? nil : LyricsResult(lines: lines, source: "NetEase", synced: true,
                                                  matchedTitle: song.name ?? title)
    }

    /// NetEase's search is fuzzy: with nothing better it returns any song of about the right
    /// length (Chinese lyrics for an English rap song), so one of a hit's names (its title, or the
    /// translated ones: "Event Horizon" for 사건의 지평선) must match the title. Among those, the
    /// one by the same artist wins over covers, and karaoke tracks are skipped.
    static func pickNetEase(_ songs: [NetEaseSearch.Song], title: String, artist: String,
                            duration: TimeInterval) -> NetEaseSearch.Song? {
        pickMatch(songs, title: title, artist: artist, duration: duration,
                  names: { [$0.name ?? ""] + ($0.alias ?? []) + ($0.transNames ?? []) },
                  artists: { ($0.artists ?? []).map(\.name) }, seconds: { ($0.duration ?? 0) / 1000 })
    }

    static func pickMatch<T>(_ items: [T], title: String, artist: String, duration: TimeInterval,
                             names: (T) -> [String], artists: (T) -> [String], seconds: (T) -> Double) -> T? {
        let wantsInst = isInstrumental(title)
        let fit = items.filter { s in
            durationOK(seconds(s), duration) && sameTitle(names(s), title)
                && (wantsInst || !names(s).contains(where: isInstrumental))
        }
        return fit.first { sameTitle(artists($0), artist) } ?? fit.first
    }

    /// Either contains the other once case, accents, spaces and punctuation are ignored.
    static func sameTitle(_ names: [String], _ title: String) -> Bool {
        let t = fold(title)
        return !t.isEmpty && names.map(fold).contains { !$0.isEmpty && ($0.contains(t) || t.contains($0)) }
    }

    static func isInstrumental(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["inst", "伴奏", "karaoke", "off vocal", "纯音乐"].contains { n.contains($0) }
    }

    private static func fold(_ s: String) -> String {
        String(String.UnicodeScalarView(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    // MARK: - HTTP

    private func get(_ url: URL) async throws -> Data? {
        try await send(URLRequest(url: url))
    }

    /// Returns the body for 2xx, nil for other definitive answers (404 …), throws on
    /// transient failures (network, timeout, 429, 5xx).
    private func send(_ req: URLRequest) async throws -> Data? {
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw TransientError()
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 || status >= 500 { throw TransientError() }
        return (200..<300).contains(status) ? data : nil
    }
}
