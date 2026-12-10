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

    func testQueueIsEmptyWhenNothingIsMarkedCurrent() throws {
        let out = try node("""
        page({'ytmusic-player-queue-item':[el('',{},{'.song-title':el('A')})]});console.log(\(YouTubeMusicPlayer.queueJS));
        """)
        XCTAssertEqual(out, "[]")
    }

    func testLyricsTabStates() throws {
        let tabs = "var t=[el('Up next',{'aria-selected':'true'}),el('Lyrics',%@)];page({'ytmusic-player-page tp-yt-paper-tab':t});"
        func run(_ attrs: String) throws -> String {
            try node(String(format: tabs, attrs) + "var r=\(YouTubeMusicPlayer.openLyricsJS);console.log(r+' '+t[1].clicked);")
        }
        XCTAssertEqual(try run("{'aria-selected':'false'}"), "opened 1")
        XCTAssertEqual(try run("{'aria-selected':'true'}"), "open 0")
        XCTAssertEqual(try run("{'disabled':''}"), "none 0")
        XCTAssertEqual(try node("page({});console.log(\(YouTubeMusicPlayer.openLyricsJS));"), "none")
        XCTAssertEqual(try node(String(format: tabs, "{}") + "\(YouTubeMusicPlayer.closeLyricsJS);console.log(t[0].clicked);"), "1")
        XCTAssertEqual(try node("page({'ytmusic-description-shelf-renderer .description':el('la\\nla')});console.log(\(YouTubeMusicPlayer.readLyricsJS));"),
                       "la\nla")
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
