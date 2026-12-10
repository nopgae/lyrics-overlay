import AppKit

/// YouTube Music in a browser tab, driven by JavaScript over Apple Events.
/// Chromium browsers need View → Developer → "Allow JavaScript from Apple Events".
final class YouTubeMusicPlayer: MusicSource {
    let id = SourceID.youtubeMusic

    struct Browser {
        var name: String
        var bundleID: String
        var chromium = true

        /// Safari: `do JavaScript js in t`; Chromium: `execute t javascript js` (the Safari form doesn't compile there).
        func command(_ js: String) -> String {
            chromium ? "execute t javascript \(js)" : "do JavaScript \(js) in t"
        }
    }

    static let browsers = [
        Browser(name: "Safari", bundleID: "com.apple.Safari", chromium: false),
        Browser(name: "Google Chrome", bundleID: "com.google.Chrome"),
        Browser(name: "Brave Browser", bundleID: "com.brave.Browser"),
        Browser(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac"),
        Browser(name: "Arc", bundleID: "company.thebrowser.Browser"),
        Browser(name: "Chromium", bundleID: "org.chromium.Chromium"),
        Browser(name: "Aside", bundleID: "at.studio.AsideBrowser"),
        Browser(name: "ego lite", bundleID: "com.citrolabs.ego.lite"),
    ]

    /// Browser that was playing last time; checked first.
    private var lastBrowser: String?

    /// Song position and length. YT Music plays gaplessly into one <video>, so its currentTime keeps
    /// counting across songs; the player API (or, failing that, the bar's "1:23 / 3:45") is per song.
    static let timeJS = """
    function ytTime(v){var p=document.getElementById('movie_player');\
    if(p&&typeof p.getCurrentTime==='function'&&p.getDuration()>0)return {cur:p.getCurrentTime(),dur:p.getDuration(),api:p};\
    var i=document.querySelector('.time-info.ytmusic-player-bar');var s=i?i.textContent.split('/'):[];\
    function sec(x){return x.trim().split(':').reduce(function(a,b){return a*60+(+b||0);},0);}\
    if(s.length===2&&sec(s[1])>0)return {cur:sec(s[0]),dur:sec(s[1])};\
    return {cur:v.currentTime,dur:v.duration||0};}
    """

    /// The playing song's title: mediaSession metadata is what YT Music shows in Control Center; DOM is the fallback.
    static let titleJS = """
    function ytTitle(){var m=navigator.mediaSession&&navigator.mediaSession.metadata;\
    var t=document.querySelector('.title.ytmusic-player-bar');return (m&&m.title)||(t?t.textContent.trim():'');}
    """

    /// Unverified against the live page: the YouTube player marks itself `.ad-showing` during ads.
    static let adSelector = "#movie_player.ad-showing,.html5-video-player.ad-showing"

    static let stateJS = """
    (function(){\(timeJS)\(titleJS)var v=document.querySelector('video');if(!v)return '';\
    if(document.querySelector('\(adSelector)'))return JSON.stringify({ad:true});\
    var m=navigator.mediaSession&&navigator.mediaSession.metadata;\
    var a=document.querySelector('.byline.ytmusic-player-bar a');\
    var art='';if(m&&m.artwork&&m.artwork.length){art=m.artwork[m.artwork.length-1].src;}\
    var tm=ytTime(v);\
    return JSON.stringify({title:ytTitle(),\
    artist:(m&&m.artist)||(a?a.textContent.trim():''),album:(m&&m.album)||'',artwork:art,\
    currentTime:tm.cur,duration:tm.dur,paused:v.paused});})()
    """

    /// The queue's entries. Each one is wrapped with its other version (the music video of a song, or
    /// the song of a video) in a hidden `#counterpart-renderer`: those are skipped (live page, 12/11).
    static let queueItemsJS = """
    function ytQueue(){return [].slice.call(document.querySelectorAll('ytmusic-player-queue-item'))\
    .filter(function(e){return !(e.parentElement&&e.parentElement.id==='counterpart-renderer');});}
    """

    /// The queue entries after the playing one (the queue panel exists even while closed).
    /// Covers come from the entry's data: its <img> holds a placeholder until scrolled into view.
    /// shortcut: capped at 100 (radio/automix queues grow without end); raise if longer queues matter.
    static let queueJS = """
    (function(){\(queueItemsJS)var q=ytQueue();\
    var cur=q.findIndex(function(e){var s=e.getAttribute('play-button-state');\
    return e.hasAttribute('selected')||s==='playing'||s==='paused';});\
    if(cur<0)return '[]';\
    return JSON.stringify(q.slice(cur+1,cur+101).map(function(e){\
    function x(s){var n=e.querySelector(s);return n?n.textContent.trim():'';}\
    var im=e.querySelector('img'),th=e.data&&e.data.thumbnail&&e.data.thumbnail.thumbnails;\
    return {title:x('.song-title'),artist:x('.byline'),duration:x('.duration'),\
    art:th&&th.length?th[th.length-1].url:(im?im.src:'')};}));})()
    """

    private struct QueueItem: Decodable {
        var title: String
        var artist: String
        var duration: String
        var art: String
    }

    /// The tracks queued after the current one, with cover URLs scaled up to 544 px.
    func upcoming() async -> [(track: RecentTrack, artworkURL: URL?)] {
        guard let b = Self.browsers.first(where: { $0.name == lastBrowser }),
              let raw = await runJS(Self.queueJS, in: b, cache: true),
              let items = try? JSONDecoder().decode([QueueItem].self, from: Data(raw.utf8)) else { return [] }
        return items.filter { !$0.title.isEmpty }.map { i in
            (RecentTrack(title: i.title, artist: i.artist, album: "", duration: Self.seconds(i.duration)),
             i.art.hasPrefix("http") ? URL(string: Self.largeThumbnail(i.art)) : nil)
        }
    }

    // The player page's side panel tabs are Up next, Lyrics, Comments, Related (live page, 12/11);
    // Lyrics is disabled when there are none.
    /// "none", "open" (already showing), or "opened:<tab that was showing>".
    static let openLyricsJS = """
    (function(){var ts=document.querySelectorAll('ytmusic-player-page tp-yt-paper-tab');var t=ts[1];\
    if(!t||t.hasAttribute('disabled')||t.getAttribute('aria-disabled')==='true')return 'none';\
    if(t.getAttribute('aria-selected')==='true')return 'open';\
    var was=0;for(var i=0;i<ts.length;i++){if(ts[i].getAttribute('aria-selected')==='true')was=i;}\
    t.click();return 'opened:'+was;})()
    """
    /// The tab's text with the title playing at the same moment, so a song change mid-read is caught.
    static let readLyricsJS = """
    (function(){\(titleJS)var d=document.querySelector('ytmusic-description-shelf-renderer .description');\
    return JSON.stringify({title:ytTitle(),text:d?d.textContent:''});})()
    """
    static func closeLyricsJS(tab: Int) -> String {
        "(function(){var t=document.querySelectorAll('ytmusic-player-page tp-yt-paper-tab')[\(tab)];if(t)t.click();return '';})()"
    }

    struct PageLyrics: Decodable, Equatable {
        var title: String
        var text: String
    }

    enum PageLyricsStep: Equatable {
        case accept(String)
        case wait
        /// Another song is playing now: whatever the tab shows isn't the requested song's.
        case songChanged
    }

    /// What one read of the Lyrics tab means for the song titled `title`.
    static func judge(_ read: PageLyrics?, title: String, stale: String, freshlyOpened: Bool) -> PageLyricsStep {
        guard let read else { return .wait }
        if read.title != title { return .songChanged }
        // A tab we just opened shows the previous song's text until the new one loads; an open tab updates by itself.
        if read.text.isEmpty || (freshlyOpened && read.text == stale) { return .wait }
        return .accept(read.text)
    }

    /// The page's own (unsynced) lyrics for the song titled `title`, read from its Lyrics tab; the tab
    /// that was showing is switched back afterwards. nil if the song changes while the tab loads.
    /// shortcut: a song re-read right after its own lyrics (Refresh) times out as "none".
    func pageLyrics(title: String) async -> [String]? {
        guard let b = Self.browsers.first(where: { $0.name == lastBrowser }) else { return nil }
        let stale = await readPageLyrics(b)?.text ?? ""
        guard let state = await runJS(Self.openLyricsJS, in: b), state != "none", !state.isEmpty else { return nil }
        let previousTab = state.hasPrefix("opened:") ? Int(state.dropFirst("opened:".count)) : nil
        var text = ""
        reading: for _ in 0..<4 {
            try? await Task.sleep(for: .seconds(1.5))
            switch Self.judge(await readPageLyrics(b), title: title, stale: stale, freshlyOpened: previousTab != nil) {
            case .accept(let t): text = t; break reading
            case .wait: continue
            case .songChanged: break reading
            }
        }
        if let previousTab { _ = await runJS(Self.closeLyricsJS(tab: previousTab), in: b) }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines
    }

    private func readPageLyrics(_ b: Browser) async -> PageLyrics? {
        guard let raw = await runJS(Self.readLyricsJS, in: b) else { return nil }
        return try? JSONDecoder().decode(PageLyrics.self, from: Data(raw.utf8))
    }

    /// Plays the queue entry with this title (the queue keeps songs already played, too).
    func play(_ track: RecentTrack) async {
        await control(Self.playJS(title: track.title, artist: track.artist))
    }

    static func playJS(title: String, artist: String) -> String {
        """
        (function(){\(queueItemsJS)var want=\(jsLiteral(title)),by=\(jsLiteral(artist));var q=ytQueue();\
        function x(e,s){var n=e.querySelector(s);return n?n.textContent.trim():'';}\
        var e=q.find(function(e){return x(e,'.song-title')===want&&(!by||x(e,'.byline').indexOf(by)>=0);})\
        ||q.find(function(e){return x(e,'.song-title')===want;});if(!e)return '';\
        var b=e.querySelector('ytmusic-play-button-renderer')||e;b.click();return 'ok';})()
        """
    }

    /// "3:45" or "1:02:03" → seconds; 0 when unknown.
    static func seconds(_ text: String) -> TimeInterval {
        text.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    /// Queue thumbnails are 60 px (`…=w60-h60-l90-rj`); Google's image CDN serves any size.
    static func largeThumbnail(_ url: String) -> String {
        url.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w544-h544", options: .regularExpression)
    }

    private struct State: Decodable {
        var ad: Bool?
        var title: String?
        var artist: String?
        var album: String?
        var artwork: String?
        var currentTime: Double?
        var duration: Double?
        var paused: Bool?
    }

    func snapshot() async -> PlaybackSnapshot? {
        // Fast path: the browser that was playing last time
        if let last = lastBrowser, let b = Self.browsers.first(where: { $0.name == last }),
           let s = await query(b), !s.isPaused {
            return s
        }
        // Full scan — a playing tab wins over a paused one
        var pausedHit: (String, PlaybackSnapshot)?
        for b in Self.browsers {
            guard let s = await query(b) else { continue }
            if !s.isPaused {
                lastBrowser = b.name
                return s
            }
            if pausedHit == nil { pausedHit = (b.name, s) }
        }
        lastBrowser = pausedHit?.0
        return pausedHit?.1
    }

    private func query(_ b: Browser) async -> PlaybackSnapshot? {
        guard isRunning(b.bundleID) else { return nil }
        let start = Date()
        guard let raw = await runJS(Self.stateJS, in: b), !raw.isEmpty,
              let state = try? JSONDecoder().decode(State.self, from: Data(raw.utf8)) else { return nil }
        if state.ad == true {
            return PlaybackSnapshot(source: id, title: "", artist: "", album: "", position: 0, duration: 0,
                                    isPaused: false, fetchedAt: start, isAd: true)
        }
        guard let title = state.title, !title.isEmpty else { return nil }
        return PlaybackSnapshot(
            source: id,
            title: title,
            artist: state.artist ?? "",
            album: state.album ?? "",
            position: state.currentTime ?? 0,
            duration: state.duration ?? 0,
            isPaused: state.paused ?? false,
            fetchedAt: start.addingTimeInterval(Date().timeIntervalSince(start) / 2),
            artworkURL: (state.artwork?.isEmpty == false) ? URL(string: state.artwork!) : nil
        )
    }

    /// Runs `js` in the first music.youtube.com tab of `b` and returns its string result.
    private func runJS(_ js: String, in b: Browser, cache: Bool = true) async -> String? {
        await AppleScriptRunner.shared.run(Self.script(js, in: b), cache: cache)?.stringValue
    }

    static func script(_ js: String, in b: Browser) -> String {
        """
        if application \(appleScriptLiteral(b.name)) is not running then return ""
        tell application \(appleScriptLiteral(b.name))
            repeat with w in windows
                repeat with t in tabs of w
                    if URL of t contains "music.youtube.com" then
                        return (\(b.command(appleScriptLiteral(js)))) as string
                    end if
                end repeat
            end repeat
        end tell
        return ""
        """
    }

    @discardableResult
    private func control(_ js: String) async -> String? {
        guard let b = Self.browsers.first(where: { $0.name == lastBrowser }) else { return nil }
        return await runJS(js, in: b, cache: false)
    }

    func artwork(for snapshot: PlaybackSnapshot) async -> NSImage? {
        await downloadArtwork(snapshot.artworkURL)
    }

    func playPause() async {
        await control("(function(){var v=document.querySelector('video');if(v){v.paused?v.play():v.pause();}return '';})()")
    }
    func next() async {
        await control("(function(){var b=document.querySelector('.next-button');if(b)b.click();return '';})()")
    }
    func previous() async {
        await control("(function(){var b=document.querySelector('.previous-button');if(b)b.click();return '';})()")
    }
    func seek(to seconds: TimeInterval) async {
        // Move the shared <video> by the difference, so the gapless offset is kept.
        await control("(function(){\(Self.timeJS)var v=document.querySelector('video');if(!v)return '';var tm=ytTime(v);"
            + "if(tm.api&&typeof tm.api.seekTo==='function'){tm.api.seekTo(\(seconds),true);}"
            + "else{v.currentTime+=\(seconds)-tm.cur;}return '';})()")
    }
}

/// JavaScript string literal (JSON-escaped, so quotes and newlines are safe).
private func jsLiteral(_ s: String) -> String {
    (try? String(data: JSONEncoder().encode(s), encoding: .utf8)) ?? "''"
}
