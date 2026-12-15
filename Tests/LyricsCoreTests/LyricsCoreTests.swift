import XCTest
@testable import LyricsCore

final class LRCParserTests: XCTestCase {
    func testParsesTimestampsAndSkipsTags() {
        let lines = LRCParser.parse("[ar:Someone]\n[00:12.50]Hello\n[01:02:25]World\n\n[00:05.00][00:30.00]Chorus")
        XCTAssertEqual(lines.map(\.text), ["Chorus", "Hello", "Chorus", "World"])
        XCTAssertEqual(lines.map(\.time), [5, 12.5, 30, 62.25])
    }
}

final class LRCParserEdgeTests: XCTestCase {
    func testWindowsLineEndingsAndMillisecondPrecision() {
        let lines = LRCParser.parse("[00:01.123]One\r\n[00:02.5]Two\r\n")
        XCTAssertEqual(lines.map(\.text), ["One", "Two"])
        XCTAssertEqual(lines[0].time, 1.123, accuracy: 0.0001)
        XCTAssertEqual(lines[1].time, 2.5, accuracy: 0.0001)
    }

    func testKeepsEmptyLinesAsGaps() {
        // An empty timed line ends the previous line (an instrumental break)
        let lines = LRCParser.parse("[00:01.00]Sing\n[00:04.00]\n[00:09.00]Again")
        XCTAssertEqual(lines.map(\.text), ["Sing", "", "Again"])
    }

    func testLongTracksAndUntimedText() {
        let lines = LRCParser.parse("Untimed header\n[10:00.00]Ten minutes in\n[123:04.00]Two hours in")
        XCTAssertEqual(lines.map(\.time), [600, 7384])
    }

    func testEmptyInput() {
        XCTAssertTrue(LRCParser.parse("").isEmpty)
        XCTAssertTrue(LRCParser.parse("[ar:Only tags]\n[ti:Nothing timed]").isEmpty)
    }
}

final class LRCFileTests: XCTestCase {
    func testLoadsCP949KoreanFile() throws {
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".lrc")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap("[00:01.00]안녕하세요\n[00:03.50]가사".data(using: cp949)).write(to: url)
        XCTAssertEqual(LRCParser.load(contentsOf: url)?.map(\.text), ["안녕하세요", "가사"])
    }

    func testLoadsUTF8File() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".lrc")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("[00:02.00]Hello 世界".utf8).write(to: url)
        XCTAssertEqual(LRCParser.load(contentsOf: url)?.first?.text, "Hello 世界")
    }
}

final class SyncEngineTests: XCTestCase {
    let lines = [LyricLine(time: 10, text: "a"), LyricLine(time: 20, text: "b"), LyricLine(time: 30, text: "c")]

    func testIndex() {
        XCTAssertNil(SyncEngine.index(at: 5, in: lines))
        XCTAssertEqual(SyncEngine.index(at: 10, in: lines), 0)
        XCTAssertEqual(SyncEngine.index(at: 29.9, in: lines), 1)
        XCTAssertEqual(SyncEngine.index(at: 99, in: lines), 2)
        XCTAssertNil(SyncEngine.index(at: 1, in: []))
    }

    func testNextTime() {
        XCTAssertEqual(SyncEngine.nextTime(after: nil, in: lines), 10)
        XCTAssertEqual(SyncEngine.nextTime(after: 1, in: lines), 30)
        XCTAssertNil(SyncEngine.nextTime(after: 2, in: lines))
    }
}

final class LyricPagerTests: XCTestCase {
    func testShortLineIsOnePage() {
        XCTAssertEqual(LyricPager.pages("Hello world", maxLength: 40), ["Hello world"])
    }

    func testSplitsAtSpaces() {
        let pages = LyricPager.pages("I'm in love with the shape of you, we push and pull like a magnet do", maxLength: 30)
        XCTAssertEqual(pages, ["I'm in love with the shape of", "you, we push and pull like a", "magnet do"])
        XCTAssertTrue(pages.allSatisfy { $0.count <= 30 })
    }

    func testHardSplitsTextWithoutSpaces() {
        XCTAssertEqual(LyricPager.pages("あいうえおかきくけこさしすせそ", maxLength: 6), ["あいうえおか", "きくけこさし", "すせそ"])
    }

    func testPageTiming() {
        XCTAssertEqual(LyricPager.page(at: 0.5, duration: 4, count: 2).index, 0)
        XCTAssertEqual(LyricPager.page(at: 0.5, duration: 4, count: 2).nextPageAt, 2)
        XCTAssertEqual(LyricPager.page(at: 2.1, duration: 4, count: 2).index, 1)
        XCTAssertNil(LyricPager.page(at: 2.1, duration: 4, count: 2).nextPageAt)
        XCTAssertEqual(LyricPager.page(at: 99, duration: 4, count: 3).index, 2)
    }
}

final class TitleCleanerTests: XCTestCase {
    func testTitle() {
        XCTAssertEqual(TitleCleaner.title("Dynamite (Official MV)"), "Dynamite")
        XCTAssertEqual(TitleCleaner.title("Song [Official Music Video]"), "Song")
        XCTAssertEqual(TitleCleaner.title("Hype Boy (feat. X)"), "Hype Boy")
        XCTAssertEqual(TitleCleaner.title("Normal Song"), "Normal Song")
        XCTAssertEqual(TitleCleaner.title("(Official Video)"), "(Official Video)")
        XCTAssertEqual(TitleCleaner.artist("NewJeans - Topic"), "NewJeans")
    }

    func testMoreYouTubeNoise() {
        XCTAssertEqual(TitleCleaner.title("Song (Lyrics)"), "Song")
        XCTAssertEqual(TitleCleaner.title("Song (Lyric Video)"), "Song")
        XCTAssertEqual(TitleCleaner.title("Song [MV]"), "Song")
        XCTAssertEqual(TitleCleaner.title("Song (Remastered 2011)"), "Song")
        XCTAssertEqual(TitleCleaner.title("Song ft. Someone"), "Song")
        XCTAssertEqual(TitleCleaner.title("Song (Official Audio) [4K]"), "Song")
        // Remix and live versions are different recordings: kept
        XCTAssertEqual(TitleCleaner.title("My Humps (JBroadway Remix)"), "My Humps (JBroadway Remix)")
        XCTAssertEqual(TitleCleaner.artist("IU"), "IU")
    }

    func testArtistInTheTitle() {
        let s = TitleCleaner.splitArtist("MASHONDA - Love Changes (Remix)")
        XCTAssertEqual(s?.artist, "MASHONDA")
        XCTAssertEqual(s?.title, "Love Changes (Remix)")
        XCTAssertEqual(TitleCleaner.splitArtist("Doja Cat – Kiss Me More (Official Video) ft. SZA")?.title, "Kiss Me More")
        XCTAssertNil(TitleCleaner.splitArtist("Hype Boy"))
        XCTAssertNil(TitleCleaner.splitArtist("Up-Tempo"), "a hyphen inside a word is not a separator")
        XCTAssertNil(TitleCleaner.splitArtist("Yesterday - Remastered 2009"))
        XCTAssertNil(TitleCleaner.splitArtist("Song - 2015 Remaster"))
        XCTAssertNil(TitleCleaner.splitArtist("Song - Live at Wembley"))
        XCTAssertNil(TitleCleaner.splitArtist("Song - Radio Edit"))
        XCTAssertNil(TitleCleaner.splitArtist("Song - Acoustic Version"))
        XCTAssertNil(TitleCleaner.splitArtist("Song - From \"Movie\""))
    }
}

final class LyricsFetcherTests: XCTestCase {
    func testDurationTolerance() {
        XCTAssertFalse(LyricsFetcher.durationOK(200, 179))
        XCTAssertTrue(LyricsFetcher.durationOK(181, 179))
        XCTAssertTrue(LyricsFetcher.durationOK(0, 179))
    }

    func testPrefersOriginalScriptOverRomanizedExactMatch() {
        let roman = [LyricLine(time: 29, text: "Nuga naege mweoradeun")]
        let hangul = [LyricLine(time: 29, text: "누가 내게 뭐래던")]
        let english = [LyricLine(time: 10, text: "Hello")]
        // Most candidates are Hangul → the romanized exact match loses
        XCTAssertEqual(LyricsFetcher.pickSynced(exact: roman, candidates: [hangul, roman, hangul])?.first?.text, "누가 내게 뭐래던")
        // An English song keeps its exact match even if one candidate is a Korean translation
        XCTAssertEqual(LyricsFetcher.pickSynced(exact: english, candidates: [english, english, hangul])?.first?.text, "Hello")
        // A Hangul exact match is kept
        XCTAssertEqual(LyricsFetcher.pickSynced(exact: hangul, candidates: [roman, roman])?.first?.text, "누가 내게 뭐래던")
        XCTAssertNil(LyricsFetcher.pickSynced(exact: nil, candidates: []))
        XCTAssertTrue(LyricsFetcher.durationOK(200, 0))
    }

    func testNetEaseHitMustShareTheTitle() {
        XCTAssertFalse(LyricsFetcher.sameTitle(["稳稳的幸福"], "Percocets"))
        XCTAssertTrue(LyricsFetcher.sameTitle(["Percocets"], "percocets"))
        XCTAssertTrue(LyricsFetcher.sameTitle(["Hype Boy"], "Hype Boy (Official Audio)"))
        XCTAssertTrue(LyricsFetcher.sameTitle(["红豆", "Red Bean"], "Red Bean"))
        XCTAssertTrue(LyricsFetcher.sameTitle(["Café"], "CAFE"))
        XCTAssertFalse(LyricsFetcher.sameTitle(["!!!"], "Percocets"))
    }

    private typealias Song = LyricsFetcher.NetEaseSearch.Song
    private func song(_ id: Int, _ name: String, _ artists: [String], _ secs: Double,
                      alias: [String]? = nil, trans: [String]? = nil) -> Song {
        Song(id: id, name: name, alias: alias, transNames: trans,
             artists: artists.map { .init(name: $0) }, duration: secs * 1000)
    }

    func testNetEasePickIgnoresUnrelatedSongsOfTheSameLength() {
        // What NetEase answered for "Percocets West Coast 4 Life" while its cookie was sent.
        let songs = [song(1, "稳稳的幸福", ["陈奕迅"], 151), song(2, "平凡之路", ["朴树"], 150)]
        XCTAssertNil(LyricsFetcher.pickNetEase(songs, title: "Percocets", artist: "West Coast 4 Life", duration: 151))
    }

    func testNetEasePickFindsKoreanSongByItsEnglishTitle() {
        let songs = [song(1, "사건의 지평선", ["윤하 (YOUNHA)"], 300.8, alias: ["Event Horizon"], trans: ["事件的地平线"]),
                     song(2, "Event Horizon", ["Benn"], 23.9)]
        XCTAssertEqual(LyricsFetcher.pickNetEase(songs, title: "Event Horizon", artist: "YOUNHA", duration: 301)?.id, 1)
        XCTAssertEqual(LyricsFetcher.pickNetEase(songs, title: "사건의 지평선", artist: "윤하", duration: 301)?.id, 1)
    }

    func testNetEasePickFindsChineseSongByTranslatedTitle() {
        let songs = [song(1, "红豆", ["王菲"], 254, trans: ["Red Bean"])]
        XCTAssertEqual(LyricsFetcher.pickNetEase(songs, title: "Red Bean", artist: "Faye Wong", duration: 255)?.id, 1)
    }

    func testNetEasePickPrefersTheArtistOverCoversAndSkipsKaraoke() {
        let songs = [song(1, "(G)I-DLE - Nxde (Inst) 伴奏", ["鞠欣慧"], 178.9),
                     song(2, "Nxde", ["桃酱酱酱酱"], 178.5),
                     song(3, "Nxde", ["i-dle"], 178.5, trans: ["赤裸"])]
        XCTAssertEqual(LyricsFetcher.pickNetEase(songs, title: "Nxde", artist: "(G)I-DLE", duration: 178)?.id, 3)
        // No original in the results: a cover's lyrics are still the song's lyrics.
        XCTAssertEqual(LyricsFetcher.pickNetEase(Array(songs.prefix(2)), title: "Nxde", artist: "(G)I-DLE", duration: 178)?.id, 2)
        // Asked for the instrumental itself: fine.
        XCTAssertEqual(LyricsFetcher.pickNetEase(songs, title: "Nxde (Inst)", artist: "鞠欣慧", duration: 179)?.id, 1)
    }

    func testNetEasePickToleratesFeatAndBracketsEitherWay() {
        let songs = [song(1, "Kiss Me More", ["Doja Cat", "SZA"], 208.7)]
        XCTAssertEqual(LyricsFetcher.pickNetEase(songs, title: "Kiss Me More (feat. SZA)", artist: "Doja Cat", duration: 208)?.id, 1)
        let feat = [song(2, "Kiss Me More (feat. SZA)", ["Doja Cat"], 208.7)]
        XCTAssertEqual(LyricsFetcher.pickNetEase(feat, title: "Kiss Me More", artist: "Doja Cat & SZA", duration: 208)?.id, 2)
        // Length still decides between recordings.
        XCTAssertNil(LyricsFetcher.pickNetEase(songs, title: "Kiss Me More", artist: "Doja Cat", duration: 316))
    }

    func testEstimatedTimingSpreadsOverTrack() {
        let lines = LyricsFetcher.estimateTiming(["a", "b", "c"], duration: 120)
        XCTAssertEqual(lines.map(\.time), [15, 45, 75])
    }

    /// Network failures must not be cached as "not found".
    func testOfflineMissIsNotCached() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FailingProtocol.self]
        let fetcher = LyricsFetcher(session: URLSession(configuration: config))
        let q = TrackQuery(title: "Hype Boy", artist: "NewJeans", duration: 179)
        let first = await fetcher.search(q)
        XCTAssertNil(first)
        FailingProtocol.calls = 0
        _ = await fetcher.search(q)
        XCTAssertGreaterThan(FailingProtocol.calls, 0, "second search should hit the network again")
    }

    /// Found lyrics survive a new fetcher (= app relaunch) without touching the network.
    func testDiskCacheServesFoundLyricsOffline() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let q = TrackQuery(title: "Song", artist: "Artist", duration: 100)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CannedLRCLIBProtocol.self]
        let online = LyricsFetcher(session: URLSession(configuration: config), cacheDirectory: dir)
        let first = await online.search(q)
        XCTAssertEqual(first?.lines.first?.text, "Hello")

        let offlineConfig = URLSessionConfiguration.ephemeral
        offlineConfig.protocolClasses = [FailingProtocol.self]
        FailingProtocol.calls = 0
        let relaunched = LyricsFetcher(session: URLSession(configuration: offlineConfig), cacheDirectory: dir)
        let second = await relaunched.search(q)
        XCTAssertEqual(second, first)
        XCTAssertEqual(FailingProtocol.calls, 0)

        await relaunched.forget(q)
        let afterForget = await relaunched.search(q)
        XCTAssertNil(afterForget, "forgotten lyrics must not come back from disk")
    }

    /// A radio edit and the album version share title and artist: the cached lyrics of one
    /// must not be served for the other (their timings differ).
    func testCachedLyricsAreNotServedForAnotherLength() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CannedLRCLIBProtocol.self]  // answers with a 100 s track
        let online = LyricsFetcher(session: URLSession(configuration: config), cacheDirectory: dir)
        let album = await online.search(TrackQuery(title: "Song", artist: "Artist", duration: 100))
        XCTAssertNotNil(album)

        let offlineConfig = URLSessionConfiguration.ephemeral
        offlineConfig.protocolClasses = [FailingProtocol.self]
        let offline = LyricsFetcher(session: URLSession(configuration: offlineConfig), cacheDirectory: dir)
        let edit = await offline.search(TrackQuery(title: "Song", artist: "Artist", duration: 240))
        XCTAssertNil(edit, "the 100 s lyrics were served for a 240 s track")
        let sameLength = await offline.search(TrackQuery(title: "Song", artist: "Artist", duration: 101))
        XCTAssertEqual(sameLength, album, "within the tolerance it is the same recording")
        let unknownLength = await offline.search(TrackQuery(title: "Song", artist: "Artist"))
        XCTAssertEqual(unknownLength, album)
    }

    /// Cache files written before lengths were stored still load.
    func testOldCacheFileWithoutLengthStillLoads() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CannedLRCLIBProtocol.self]
        let q = TrackQuery(title: "Old", artist: "Entry", duration: 100)
        _ = await LyricsFetcher(session: URLSession(configuration: config), cacheDirectory: dir).search(q)
        // Rewrite the file the way 1.0 saved it: no "duration" field
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["duration"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        let offlineConfig = URLSessionConfiguration.ephemeral
        offlineConfig.protocolClasses = [FailingProtocol.self]
        let offline = LyricsFetcher(session: URLSession(configuration: offlineConfig), cacheDirectory: dir)
        let hit = await offline.search(TrackQuery(title: "Old", artist: "Entry", duration: 240))
        XCTAssertEqual(hit?.lines.first?.text, "Hello", "an entry without a length can't be checked, so it is trusted")
    }

    func testFreeTextSearchFindsLyricsLRCLIBMarkedInstrumental() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InstrumentalLRCLIBProtocol.self]
        let fetcher = LyricsFetcher(session: URLSession(configuration: config))
        InstrumentalLRCLIBProtocol.freeTextAsked = 0
        let r = await fetcher.search(TrackQuery(title: "Kiss Me More", artist: "Doja Cat", duration: 208))
        XCTAssertEqual(r?.lines.first?.text, "Right one", "same title, length and artist; the uploader's copy only if none")
        XCTAssertEqual(r?.source, "LRCLIB")
        XCTAssertEqual(InstrumentalLRCLIBProtocol.freeTextAsked, 1)
    }

    func testArtistInTheTitleIsSearchedToo() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RealArtistOnlyProtocol.self]
        let fetcher = LyricsFetcher(session: URLSession(configuration: config))
        let r = await fetcher.search(TrackQuery(title: "MASHONDA - Love Changes", artist: "Toka KKK", duration: 240))
        XCTAssertEqual(r?.lines.first?.text, "Found")
    }

    func testUnsyncedCacheIsCheckedOnceForSyncedLyrics() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        func fetcher(_ proto: URLProtocol.Type) -> LyricsFetcher {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [proto]
            return LyricsFetcher(session: URLSession(configuration: config), cacheDirectory: dir)
        }
        let q = TrackQuery(title: "Old", artist: "Entry", duration: 100)
        // As the app saves YouTube Music page lyrics when the databases had none.
        await fetcher(FailingProtocol.self).store(q, LyricsResult(lines: [LyricLine(time: 5, text: "Page")],
                                                                  source: "YouTube Music", synced: false))

        let offline = await fetcher(FailingProtocol.self).search(q)
        XCTAssertEqual(offline?.lines.first?.text, "Page", "offline: the saved copy still shows")

        let online = await fetcher(CannedLRCLIBProtocol.self).search(q)
        XCTAssertEqual(online?.lines.first?.text, "Hello", "synced lyrics found since then win")
        XCTAssertEqual(online?.synced, true)

        let later = await fetcher(FailingProtocol.self).search(q)
        XCTAssertEqual(later?.lines.first?.text, "Hello", "and replace the saved copy")
    }

    func testNetEaseCacheFromBeforeTheTitleCheckIsFetchedAgain() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CannedLRCLIBProtocol.self]
        let q = TrackQuery(title: "Old", artist: "Entry", duration: 100)
        _ = await LyricsFetcher(session: URLSession(configuration: config), cacheDirectory: dir).search(q)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let offlineConfig = URLSessionConfiguration.ephemeral
        offlineConfig.protocolClasses = [FailingProtocol.self]

        json["source"] = "NetEase"  // as 1.1.0 saved it: no matchedTitle
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        var hit = await LyricsFetcher(session: URLSession(configuration: offlineConfig), cacheDirectory: dir).search(q)
        XCTAssertNil(hit)

        json["matchedTitle"] = "Old"
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        hit = await LyricsFetcher(session: URLSession(configuration: offlineConfig), cacheDirectory: dir).search(q)
        XCTAssertEqual(hit?.lines.first?.text, "Hello")
    }

    /// Live LRCLIB check; skipped unless LIVE=1.
    func testLiveLRCLIB() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1")
        let r = await LyricsFetcher().search(TrackQuery(title: "Dynamite (Official MV)", artist: "BTS", duration: 199))
        XCTAssertEqual(r?.source, "LRCLIB")
        XCTAssertEqual(r?.synced, true)
        XCTAssertGreaterThan(r?.lines.count ?? 0, 20)
    }
}

/// Answers every LRCLIB request with one synced hit.
/// LRCLIB as it answers for "Kiss Me More": the plain title is marked instrumental, only free-text
/// search finds the "(feat. SZA)" uploads. Everything else (NetEase) is 404.
final class InstrumentalLRCLIBProtocol: URLProtocol {
    nonisolated(unsafe) static var freeTextAsked = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let empty = #"{"trackName":"Kiss Me More","artistName":"Doja Cat","duration":208,"instrumental":true}"#
        var status = 200, body = ""
        if url.host != "lrclib.net" {
            status = 404
        } else if url.path == "/api/get" {
            body = empty
        } else if url.query?.contains("q=") == true {
            Self.freeTextAsked += 1
            body = """
            [{"trackName":"Dua Lipa ft. DaBaby","artistName":"Doja Cat","duration":208,"syncedLyrics":"[00:01.00]Wrong title"},
             {"trackName":"Kiss Me More (feat. SZA)","artistName":"Doja Cat","duration":329,"syncedLyrics":"[00:01.00]Wrong length"},
             {"trackName":"Doja Cat - Kiss Me More ft. SZA","artistName":"7clouds","duration":209,"syncedLyrics":"[00:01.00]Uploader"},
             {"trackName":"Kiss Me More (feat. SZA)","artistName":"Doja Cat","duration":209,"syncedLyrics":"[00:01.00]Right one"}]
            """
        } else {
            body = "[\(empty)]"
        }
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// LRCLIB that knows "Love Changes" only under its real artist; everything else is not found.
final class RealArtistOnlyProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let known = items.contains { $0.name == "track_name" && $0.value == "Love Changes" }
            && items.contains { $0.name == "artist_name" && $0.value == "MASHONDA" }
        let item = #"{"trackName":"Love Changes","artistName":"MASHONDA","duration":240,"syncedLyrics":"[00:01.00]Found"}"#
        let status = url.host == "lrclib.net" && (known || url.path == "/api/search") ? 200 : 404
        let body = !known ? "[]" : url.path == "/api/search" ? "[\(item)]" : item
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class CannedLRCLIBProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let item = #"{"duration":100,"syncedLyrics":"[00:01.00]Hello\n[00:03.00]World","plainLyrics":"Hello\nWorld"}"#
        let body = request.url?.path == "/api/search" ? "[\(item)]" : item
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class FailingProtocol: URLProtocol {
    nonisolated(unsafe) static var calls = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.calls += 1
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

final class ArtworkFinderTests: XCTestCase {
    private let items = [
        ArtworkFinder.Item(trackName: "Through the Night [Piano]", artistName: "Flow Music", trackTimeMillis: 236957,
                           artworkUrl100: "https://x/piano/100x100bb.jpg"),
        ArtworkFinder.Item(trackName: "Through the Night", artistName: "IU", trackTimeMillis: 253293,
                           artworkUrl100: "https://x/iu/100x100bb.jpg"),
    ]

    func testPicksByDurationWhenStoreTranslatedTheTitle() {
        XCTAssertEqual(ArtworkFinder.pick(items, title: "밤편지", artist: "아이유", duration: 254)?.absoluteString,
                       "https://x/iu/1000x1000bb.jpg")
    }

    func testRejectsWhenNothingMatches() {
        XCTAssertNil(ArtworkFinder.pick(items, title: "밤편지", artist: "아이유", duration: 200))
        XCTAssertNil(ArtworkFinder.pick(items, title: "밤편지", artist: "아이유", duration: 0))
        XCTAssertNil(ArtworkFinder.pick(items, title: "Through the Night", artist: "Someone Else", duration: 0))
    }

    /// A music video is longer than the album cut, so the length can't match.
    func testFallsBackToTitleAndArtist() {
        XCTAssertEqual(ArtworkFinder.pick(items, title: "Through the Night (Official Video)", artist: "IU - Topic",
                                          duration: 300)?.absoluteString,
                       "https://x/iu/1000x1000bb.jpg")
    }

    /// Live iTunes check; skipped unless LIVE=1.
    func testLiveITunes() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1")
        let url = await ArtworkFinder.hiResURL(title: "Hype Boy", artist: "NewJeans", duration: 179)
        XCTAssertTrue(url?.absoluteString.hasSuffix("1000x1000bb.jpg") == true)
    }
}
