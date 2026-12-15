import AVFoundation
import LyricsCore
import XCTest
@testable import LyricsOverlay

@MainActor
final class YouTubeMusicParsingTests: XCTestCase {
    func testSeconds() {
        XCTAssertEqual(YouTubeMusicPlayer.seconds("3:45"), 225)
        XCTAssertEqual(YouTubeMusicPlayer.seconds("1:02:03"), 3723)
        XCTAssertEqual(YouTubeMusicPlayer.seconds("0:07"), 7)
        XCTAssertEqual(YouTubeMusicPlayer.seconds(""), 0)
    }

    func testLargeThumbnail() {
        XCTAssertEqual(YouTubeMusicPlayer.largeThumbnail("https://lh3.googleusercontent.com/abc=w60-h60-l90-rj"),
                       "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj")
        // i.ytimg.com video thumbnails have no size suffix: left alone
        XCTAssertEqual(YouTubeMusicPlayer.largeThumbnail("https://i.ytimg.com/vi/x/hqdefault.jpg"),
                       "https://i.ytimg.com/vi/x/hqdefault.jpg")
    }
}

@MainActor
final class PageLyricsJudgeTests: XCTestCase {
    typealias P = YouTubeMusicPlayer.PageLyrics

    func testJudge() {
        let judge = YouTubeMusicPlayer.judge
        XCTAssertEqual(judge(nil, "A", "", true), .wait)                                     // script failed
        XCTAssertEqual(judge(P(title: "A", text: ""), "A", "", true), .wait)                 // still loading
        XCTAssertEqual(judge(P(title: "A", text: "old"), "A", "old", true), .wait)           // previous song's text
        XCTAssertEqual(judge(P(title: "A", text: "old"), "A", "old", false), .accept("old")) // tab was already open
        XCTAssertEqual(judge(P(title: "A", text: "new"), "A", "old", true), .accept("new"))
        XCTAssertEqual(judge(P(title: "B", text: "new"), "A", "old", true), .songChanged)
    }
}

@MainActor
final class CoverFlowLayoutTests: XCTestCase {
    func testSpreadIsSymmetricAndTightensPastNeighbours() {
        let side: CGFloat = 100
        XCTAssertEqual(CoverFlowView.spread(0, side: side), 0)
        XCTAssertEqual(CoverFlowView.spread(1, side: side), 78, accuracy: 0.001)
        XCTAssertEqual(CoverFlowView.spread(-1, side: side), -78, accuracy: 0.001)
        // Each cover past the neighbour adds only a fifth of a side
        XCTAssertEqual(CoverFlowView.spread(3, side: side) - CoverFlowView.spread(2, side: side), 20, accuracy: 0.001)
    }

    func testEdgeShift() {
        XCTAssertEqual(CoverFlowView.edgeShift(selected: 0, count: 1, room: 50), 0)   // alone: centred
        XCTAssertEqual(CoverFlowView.edgeShift(selected: 3, count: 4, room: 50), 50)  // history only: pushed down
        XCTAssertEqual(CoverFlowView.edgeShift(selected: 0, count: 4, room: 50), -50) // queue only: pushed up
        XCTAssertEqual(CoverFlowView.edgeShift(selected: 1, count: 4, room: 50), 0)
    }

    func testPositionCaption() {
        XCTAssertEqual(CoverFlowView.position(0), "Now Playing")
        XCTAssertEqual(CoverFlowView.position(1), "Up Next")
        XCTAssertEqual(CoverFlowView.position(4), "In 4 songs")
        XCTAssertEqual(CoverFlowView.position(-2), "2 ago")
        XCTAssertEqual(CoverFlowView.position(0, playing: false), "Last Played")  // restored history, nothing playing
    }
}

/// Runs the YouTube Music page scripts in node against a fake page, so a typo in the JS
/// (which only fails silently inside the browser) shows up here. Skipped without node.
@MainActor
final class YouTubeMusicScriptTests: XCTestCase {
    /// Minimal DOM: `el(text, attrs, children)` and `page({selector: element or [elements]})`.
    private static let harness = """
    function el(text,attrs,children){return {textContent:text||'',_a:attrs||{},_c:children||{},clicked:0,
      getAttribute:function(n){return n in this._a?this._a[n]:null;},hasAttribute:function(n){return n in this._a;},
      querySelector:function(s){return this._c[s]||null;},click:function(){this.clicked++;}};}
    function page(sel){global.document={
      querySelector:function(s){var v=sel[s];return Array.isArray(v)?v[0]:(v||null);},
      querySelectorAll:function(s){var v=sel[s];return v?(Array.isArray(v)?v:[v]):[];},
      getElementById:function(id){return sel['#'+id]||null;}};}
    global.navigator={};

    """

    private func node(_ body: String) throws -> String {
        guard let path = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first(where: FileManager.default.isExecutableFile)
        else { throw XCTSkip("node not installed") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["-e", Self.harness + body]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(p.terminationStatus, 0, String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testStateUsesPerSongTimeNotTheGaplessVideoClock() throws {
        let out = try node("""
        page({'video':{currentTime:990.4,duration:1069,paused:false},
              '.time-info.ytmusic-player-bar':el('1:02 / 3:33'),
              '.title.ytmusic-player-bar':el(' Song '),'.byline.ytmusic-player-bar a':el('Artist')});
        console.log(\(YouTubeMusicPlayer.stateJS));
        """)
        let state = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any]
        XCTAssertEqual(state?["title"] as? String, "Song")
        XCTAssertEqual(state?["artist"] as? String, "Artist")
        XCTAssertEqual(state?["currentTime"] as? Double, 62)
        XCTAssertEqual(state?["duration"] as? Double, 213)
    }

    func testStatePrefersThePlayerAPI() throws {
        let out = try node("""
        page({'video':{currentTime:990.4,duration:1069,paused:true},'#movie_player':{getCurrentTime:function(){return 12.5;},getDuration:function(){return 200;}},
              '.title.ytmusic-player-bar':el('Song')});
        console.log(\(YouTubeMusicPlayer.stateJS));
        """)
        XCTAssertTrue(out.contains("\"currentTime\":12.5"), out)
        XCTAssertTrue(out.contains("\"duration\":200"), out)
        XCTAssertTrue(out.contains("\"paused\":true"), out)
    }

    func testStateIsEmptyWithoutAPlayer() throws {
        XCTAssertEqual(try node("page({});console.log(JSON.stringify(\(YouTubeMusicPlayer.stateJS)));"), "\"\"")
    }

    func testQueueListsSongsAfterTheCurrentOne() throws {
        let out = try node("""
        function item(t,a,d,attrs){return el('',attrs,{'.song-title':el(t),'.byline':el(a),'.duration':el(d),'img':{src:'https://x/'+t+'=w60-h60'}});}
        page({'ytmusic-player-queue-item':[item('A','x','1:00',{}),item('B','x','2:00',{'play-button-state':'playing'}),
              item('C','y','3:05',{}),item('D','z','4:00',{})]});
        console.log(\(YouTubeMusicPlayer.queueJS));
        """)
        let items = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [[String: String]]
        XCTAssertEqual(items?.map { $0["title"] ?? "" }, ["C", "D"])
        XCTAssertEqual(items?.first?["duration"], "3:05")
        XCTAssertEqual(items?.first?["art"], "https://x/C=w60-h60")
    }

    /// As on the live page (12/11): every entry is wrapped with its other version in a hidden
    /// #counterpart-renderer, and both halves of the current one are `selected`.
    func testQueueSkipsTheHiddenOtherVersions() throws {
        let out = try node("""
        function item(t,d,attrs,slot){var e=el('',attrs,{'.song-title':el(t),'.byline':el('x'),'.duration':el(d),'img':{src:''}});e.parentElement={id:slot};return e;}
        page({'ytmusic-player-queue-item':[item('A','3:24',{'selected':'','play-button-state':'paused'},'primary-renderer'),
              item('A','3:27',{'selected':'','play-button-state':'paused'},'counterpart-renderer'),
              item('B','2:00',{'play-button-state':'default'},'primary-renderer'),
              item('B (Official Music Video)','2:10',{'play-button-state':'default'},'counterpart-renderer'),
              item('C','1:00',{'play-button-state':'default'},'')]});
        console.log(\(YouTubeMusicPlayer.queueJS));
        """)
        let items = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [[String: String]]
        XCTAssertEqual(items?.map { $0["title"] ?? "" }, ["B", "C"])
    }

    func testPlayNeverClicksTheOtherVersion() throws {
        let out = try node("""
        function item(slot){var b=el('');var e=el('',{},{'.song-title':el('A'),'.byline':el('x'),'ytmusic-play-button-renderer':b});e.parentElement={id:slot};return e;}
        var video=item('counterpart-renderer'),song=item('primary-renderer');
        page({'ytmusic-player-queue-item':[video,song]});
        var r=\(YouTubeMusicPlayer.playJS(title: "A", artist: "x"));
        console.log(r,video._c['ytmusic-play-button-renderer'].clicked,song._c['ytmusic-play-button-renderer'].clicked);
        """)
        XCTAssertEqual(out, "ok 0 1")
    }

    /// Off-screen entries show a 1 px placeholder; their data still has the cover URLs (live page, 12/11).
    func testQueueTakesCoversFromTheEntryData() throws {
        let out = try node("""
        var cur=el('',{'selected':''},{'.song-title':el('A')});
        var lazy=el('',{},{'.song-title':el('B'),'img':{src:'data:image/gif;base64,R0lGOD'}});
        lazy.data={thumbnail:{thumbnails:[{url:'https://x/b=w60-h60'},{url:'https://x/b=w544-h544'}]}};
        page({'ytmusic-player-queue-item':[cur,lazy]});
        console.log(\(YouTubeMusicPlayer.queueJS));
        """)
        XCTAssertTrue(out.contains("\"art\":\"https://x/b=w544-h544\""), out)
    }

    func testQueueIsEmptyWhenNothingIsMarkedCurrent() throws {
        let out = try node("""
        page({'ytmusic-player-queue-item':[el('',{},{'.song-title':el('A')})]});console.log(\(YouTubeMusicPlayer.queueJS));
        """)
        XCTAssertEqual(out, "[]")
    }

    func testLyricsTabStates() throws {
        // Tab order seen on the live page (12/11)
        let tabs = "var t=[el('Up next',{'aria-selected':'true'}),el('Lyrics',%@),el('Comments',{}),el('Related',{})];page({'ytmusic-player-page tp-yt-paper-tab':t});"
        func run(_ attrs: String) throws -> String {
            try node(String(format: tabs, attrs) + "var r=\(YouTubeMusicPlayer.openLyricsJS);console.log(r+' '+t[1].clicked);")
        }
        XCTAssertEqual(try run("{'aria-selected':'false'}"), "opened:0 1")
        XCTAssertEqual(try run("{'aria-selected':'true'}"), "open 0")
        XCTAssertEqual(try run("{'disabled':''}"), "none 0")
        XCTAssertEqual(try node("page({});console.log(\(YouTubeMusicPlayer.openLyricsJS));"), "none")
    }

    func testLyricsTabRestoresTheTabThatWasShowing() throws {
        // The user was on Related: opening Lyrics reports tab 2, and closing goes back to it, not to Up next.
        let out = try node("""
        var t=[el('Up next',{}),el('Lyrics',{}),el('Comments',{}),el('Related',{'aria-selected':'true'})];page({'ytmusic-player-page tp-yt-paper-tab':t});
        var r=\(YouTubeMusicPlayer.openLyricsJS);\(YouTubeMusicPlayer.closeLyricsJS(tab: 3));
        console.log(r,t[0].clicked,t[1].clicked,t[2].clicked,t[3].clicked);
        """)
        XCTAssertEqual(out, "opened:3 0 1 0 1")
    }

    func testReadingLyricsCatchesASongChangeMidway() throws {
        // Two reads with the song changing in between, as happens while the tab is polled for up to 6 s.
        let out = try node("""
        navigator.mediaSession={metadata:{title:'Song A'}};
        var d=el('A line 1\\r\\nA line 2');page({'ytmusic-description-shelf-renderer .description':d});
        console.log(\(YouTubeMusicPlayer.readLyricsJS));
        navigator.mediaSession.metadata={title:'Song B'};d.textContent='B line 1';
        console.log(\(YouTubeMusicPlayer.readLyricsJS));
        """)
        let reads = try out.split(separator: "\n").map {
            try JSONDecoder().decode(YouTubeMusicPlayer.PageLyrics.self, from: Data($0.utf8))
        }
        XCTAssertEqual(reads.map(\.title), ["Song A", "Song B"])
        XCTAssertEqual(YouTubeMusicPlayer.judge(reads[0], title: "Song A", stale: "", freshlyOpened: true), .accept("A line 1\r\nA line 2"))
        // B's lyrics must not be stored under A
        XCTAssertEqual(YouTubeMusicPlayer.judge(reads[1], title: "Song A", stale: "", freshlyOpened: true), .songChanged)
    }

    func testReadTitleFallsBackToThePlayerBar() throws {
        let out = try node("page({'.title.ytmusic-player-bar':el(' Bar Title ')});console.log(\(YouTubeMusicPlayer.readLyricsJS));")
        XCTAssertEqual(try JSONDecoder().decode(YouTubeMusicPlayer.PageLyrics.self, from: Data(out.utf8)),
                       YouTubeMusicPlayer.PageLyrics(title: "Bar Title", text: ""))
    }

    func testStateReportsAdsInsteadOfTheAdAsASong() throws {
        let out = try node("""
        navigator.mediaSession={metadata:{title:'Some ad'}};
        page({'video':{currentTime:3,duration:15,paused:false},'\(YouTubeMusicPlayer.adSelector)':el('')});
        console.log(\(YouTubeMusicPlayer.stateJS));
        """)
        XCTAssertEqual(out, "{\"ad\":true}")
    }

    func testPlayClicksTheMatchingQueueEntry() throws {
        let setup = """
        function item(t,a){var b=el('');return el('',{},{'.song-title':el(t),'.byline':el(a),'ytmusic-play-button-renderer':b});}
        var other=item('He said "hi"','Someone else'),mine=item('He said "hi"','Hoonnie • 2:35');
        page({'ytmusic-player-queue-item':[other,mine]});
        """
        let js = YouTubeMusicPlayer.playJS(title: "He said \"hi\"", artist: "Hoonnie")
        XCTAssertEqual(try node(setup + "var r=\(js);console.log(r,other._c['ytmusic-play-button-renderer'].clicked,mine._c['ytmusic-play-button-renderer'].clicked);"),
                       "ok 0 1")
        XCTAssertEqual(try node(setup + "console.log(JSON.stringify(\(YouTubeMusicPlayer.playJS(title: "Missing", artist: ""))));"), "\"\"")
    }
}

@MainActor
final class NotchTests: XCTestCase {
    func testShouldShow() {
        let show = NotchPanelController.shouldShow
        XCTAssertFalse(show(.off, true, true))
        XCTAssertTrue(show(.auto, true, true))
        XCTAssertFalse(show(.auto, false, true))   // ♪ visible in the menu bar
        XCTAssertFalse(show(.auto, true, false))   // nothing playing
        XCTAssertTrue(show(.always, false, true))
        XCTAssertFalse(show(.always, false, false))
    }

    func testOneOddReadingDoesNotFlip() {
        let settled = NotchPanelController.settled
        XCTAssertNil(settled(true, false, false))   // first "hidden" reading: wait
        XCTAssertEqual(settled(true, true, false), true)
        XCTAssertNil(settled(true, true, true))     // already hidden
        XCTAssertEqual(settled(false, false, true), false)
    }
}

/// Compiles the AppleScript sent to each installed player against its real dictionary
/// (compiling sends nothing to the app), the check that would have caught the Chromium
/// `execute javascript` form that never compiled. Players that aren't installed are skipped.
@MainActor
final class AppleScriptCompileTests: XCTestCase {
    private func compiles(_ source: String, _ app: String) {
        var error: NSDictionary?
        let ok = NSAppleScript(source: source)?.compileAndReturnError(&error) ?? false
        XCTAssertTrue(ok, "\(app): \(String(describing: error))")
    }

    private func installed(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    func testScriptablePlayers() throws {
        let players: [ScriptablePlayer] = [AppleMusicPlayer(), SpotifyPlayer()].filter { installed($0.bundleID) }
        if players.isEmpty { throw XCTSkip("neither Music nor Spotify installed") }
        for p in players { compiles(p.snapshotScript, p.bundleID) }
    }

    func testYouTubeMusicBrowsers() throws {
        let browsers = YouTubeMusicPlayer.browsers.filter { installed($0.bundleID) }
        if browsers.isEmpty { throw XCTSkip("no supported browser installed") }
        for b in browsers {
            compiles(YouTubeMusicPlayer.script(YouTubeMusicPlayer.stateJS, in: b), b.name)
            compiles(YouTubeMusicPlayer.script(YouTubeMusicPlayer.playJS(title: "a \"b\"", artist: ""), in: b), b.name)
        }
    }
}

/// Loads a generated silent WAV with a same-named .lrc next to it. Nothing is played.
@MainActor
final class LocalFilePlayerTests: XCTestCase {
    func testLoadsFileAndSidecarLyrics() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("My Song.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_200)!
        buffer.frameLength = 88_200  // 2 s of silence
        try AVAudioFile(forWriting: wav, settings: format.settings).write(from: buffer)
        try "[00:00.50]First\n[00:01.50]Second".write(to: dir.appendingPathComponent("My Song.lrc"), atomically: true, encoding: .utf8)

        let player = LocalFilePlayer()
        try await player.load(wav)
        XCTAssertTrue(player.isLoaded)
        XCTAssertEqual(player.sidecarLyrics?.map(\.text), ["First", "Second"])
        let loaded = await player.snapshot()
        let s = try XCTUnwrap(loaded)
        XCTAssertEqual(s.title, "My Song")  // no tags: the file name
        XCTAssertEqual(s.duration, 2, accuracy: 0.05)
        XCTAssertTrue(s.isPaused)
        await player.seek(to: 1.25)
        let seeked = await player.snapshot()
        XCTAssertEqual(seeked?.position ?? 0, 1.25, accuracy: 0.05)
        player.eject()
        let ejected = await player.snapshot()
        XCTAssertNil(ejected)
        XCTAssertNil(player.sidecarLyrics)
    }

    func testFileWithoutSidecar() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("Plain.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410)!
        buffer.frameLength = 4_410
        try AVAudioFile(forWriting: wav, settings: format.settings).write(from: buffer)
        let player = LocalFilePlayer()
        try await player.load(wav)
        XCTAssertNil(player.sidecarLyrics)  // the model then searches online
        let s = await player.snapshot()
        XCTAssertEqual(s?.title, "Plain")
    }
}

/// The model with one scripted source and no network: what an ad does to the track state.
@MainActor
final class AdTransitionTests: XCTestCase {
    final class ScriptedSource: MusicSource {
        let id = SourceID.youtubeMusic
        var current: PlaybackSnapshot?
        func snapshot() async -> PlaybackSnapshot? { current }
        /// Sharp (≥ 400 px), so the model doesn't go looking for a bigger cover online.
        func artwork(for snapshot: PlaybackSnapshot) async -> NSImage? {
            let image = NSImage(size: NSSize(width: 500, height: 500))
            image.addRepresentation(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 500, pixelsHigh: 500, bitsPerSample: 8,
                                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!)
            return image
        }
        func playPause() async {}
        func next() async {}
        func previous() async {}
        func seek(to seconds: TimeInterval) async {}
    }

    final class Offline: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        override func stopLoading() {}
    }

    private let source = ScriptedSource()
    private var model: LyricsModel!
    /// nil: these tests must never touch the real history in ~/Library/Caches.
    private let historyDirectory: URL? = nil

    override func setUp() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Offline.self]
        model = LyricsModel(sources: [source], fetcher: LyricsFetcher(session: URLSession(configuration: config)),
                            historyDirectory: historyDirectory)
    }

    private func song(_ title: String, at position: TimeInterval) -> PlaybackSnapshot {
        PlaybackSnapshot(source: .youtubeMusic, title: title, artist: "Artist", album: "", position: position,
                         duration: 200, isPaused: false, fetchedAt: Date())
    }

    private let ad = PlaybackSnapshot(source: .youtubeMusic, title: "", artist: "", album: "", position: 0,
                                      duration: 0, isPaused: false, fetchedAt: Date(), isAd: true)

    /// Polls once with `snapshot` playing and waits until the model has taken it in.
    private func play(_ snapshot: PlaybackSnapshot, until done: () -> Bool) async throws {
        source.current = snapshot
        model.requestPoll()
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "model didn't reach the expected state")
    }

    func testAdHoldsTheSongAndTheSameSongResumes() async throws {
        try await play(song("Song A", at: 10)) { model.snapshot?.title == "Song A" }
        try await play(ad) { model.isAdPlaying }
        XCTAssertEqual(model.snapshot?.title, "Song A", "the ad must not replace the song")
        XCTAssertEqual(model.snapshot?.isPaused, true)
        XCTAssertEqual(model.menuBarTitle, LyricsModel.adLabel)
        XCTAssertEqual(model.recentTracks.map(\.title), ["Song A"], "the ad must not enter the history")

        try await play(song("Song A", at: 40)) { !model.isAdPlaying }
        XCTAssertEqual(model.snapshot?.isPaused, false)
        XCTAssertEqual(model.snapshot?.position ?? 0, 40, accuracy: 0.001)
        XCTAssertEqual(model.recentTracks.map(\.title), ["Song A"], "resuming isn't a new track")
    }

    func testAdThenANewSong() async throws {
        try await play(song("Song A", at: 150)) { model.snapshot?.title == "Song A" }
        try await play(ad) { model.isAdPlaying }
        try await play(song("Song B", at: 0)) { model.snapshot?.title == "Song B" }
        XCTAssertFalse(model.isAdPlaying)
        XCTAssertEqual(model.recentTracks.map(\.title), ["Song A", "Song B"])
    }

    func testAdEndsWhenThePlayerGoesAway() async throws {
        try await play(song("Song A", at: 10)) { model.snapshot?.title == "Song A" }
        try await play(ad) { model.isAdPlaying }
        source.current = nil
        for _ in 0..<3 {  // three missed polls drop the track
            model.requestPoll()
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(model.snapshot)
        XCTAssertFalse(model.isAdPlaying, "the karaoke panel and notch would say 'Ad playing' forever")
    }

    func testAdBeforeAnySong() async throws {
        try await play(ad) { model.isAdPlaying }
        XCTAssertNil(model.snapshot, "an ad alone is not a track")
        XCTAssertTrue(model.recentTracks.isEmpty)
    }
}

/// The Cover Flow history survives a relaunch, covers included (in a temporary folder).
@MainActor
final class HistoryPersistenceTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeModel(_ source: AdTransitionTests.ScriptedSource) -> LyricsModel {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AdTransitionTests.Offline.self]
        return LyricsModel(sources: [source], fetcher: LyricsFetcher(session: URLSession(configuration: config)),
                           historyDirectory: dir)
    }

    private func waitFor(_ done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "timed out")
    }

    /// Plays each title in turn and waits until its cover is on disk.
    private func play(_ titles: [String], on model: LyricsModel, _ source: AdTransitionTests.ScriptedSource) async throws {
        for title in titles {
            source.current = PlaybackSnapshot(source: .youtubeMusic, title: title, artist: "Artist", album: "",
                                              position: 0, duration: 200, isPaused: false, fetchedAt: Date())
            model.requestPoll()
            let cover = LyricsModel.coverFile("\(title)\u{1}Artist", in: dir).path
            try await waitFor { FileManager.default.fileExists(atPath: cover) }
        }
    }

    func testHistoryAndCoversComeBackAfterRelaunch() async throws {
        let source = AdTransitionTests.ScriptedSource()
        try await play(["One", "Two"], on: makeModel(source), source)

        let relaunched = makeModel(AdTransitionTests.ScriptedSource())
        XCTAssertEqual(relaunched.recentTracks.map(\.title), ["One", "Two"])
        XCTAssertEqual(relaunched.recentTracks.last?.artwork?.representations.first?.pixelsWide, 500)
    }

    func testCoversOfDroppedTracksAreDeleted() async throws {
        let source = AdTransitionTests.ScriptedSource()
        let model = makeModel(source)
        try await play((1...(LyricsModel.recentLimit + 2)).map { "Song \($0)" }, on: model, source)
        let covers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(covers.count, LyricsModel.recentLimit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LyricsModel.coverFile("Song 1\u{1}Artist", in: dir).path))
        XCTAssertEqual(makeModel(AdTransitionTests.ScriptedSource()).recentTracks.count, LyricsModel.recentLimit)
    }
}

/// Refresh (refetchLyrics) must reach the network again even after a cached miss or a cached hit.
@MainActor
final class RefetchTests: XCTestCase {
    /// LRCLIB answering with `lyric` as its only synced line, or 404 everywhere while it is nil.
    final class Switchable: URLProtocol {
        nonisolated(unsafe) static var lyric: String?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            var status = 404, body = ""
            if url.host == "lrclib.net", let lyric = Self.lyric {
                let item = #"{"trackName":"Song","artistName":"Artist","duration":200,"syncedLyrics":"[00:01.00]\#(lyric)"}"#
                status = 200
                body = url.path == "/api/get" ? item : "[\(item)]"
            }
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func waitFor(_ done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "timed out")
    }

    func testRefreshAfterAMissAndAfterAHit() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Switchable.self]
        let source = AdTransitionTests.ScriptedSource()
        let model = LyricsModel(sources: [source], fetcher: LyricsFetcher(session: URLSession(configuration: config)),
                                historyDirectory: nil)
        Switchable.lyric = nil
        source.current = PlaybackSnapshot(source: .youtubeMusic, title: "Song", artist: "Artist", album: "",
                                          position: 10, duration: 200, isPaused: false, fetchedAt: Date())
        model.requestPoll()
        try await waitFor { model.lyricsStatus == "No lyrics found" }

        Switchable.lyric = "Added later"  // someone uploads them
        model.refetchLyrics()
        try await waitFor { model.lyrics.first?.text == "Added later" }

        Switchable.lyric = "Corrected"  // and fixes them
        model.refetchLyrics()
        try await waitFor { model.lyrics.first?.text == "Corrected" }
    }
}
