import AppKit
import CoreImage
import CryptoKit
import LyricsCore
import Observation
import UniformTypeIdentifiers

/// App state: which track is playing, its lyrics, and the current line.
///
/// Music.app and Spotify post distributed notifications on every play, pause and
/// track change, which trigger an immediate poll; while one of them is active the
/// poll loop only re-polls every few seconds to catch seeks. YouTube Music has no
/// notifications and is polled every second.
@MainActor
@Observable
final class LyricsModel {
    // MARK: Published state

    private(set) var snapshot: PlaybackSnapshot?
    private(set) var artwork: NSImage? {
        didSet {
            artworkColor = artwork.flatMap(Self.averageColor)
            artworkPalette = artwork.flatMap(Self.gridPalette) ?? []
            if let i = recentTracks.indices.last, recentTracks[i].key == snapshot?.trackKey {
                recentTracks[i].artwork = artwork
                saveCover(recentTracks[i])
            }
        }
    }
    /// Tracks played recently (kept across launches), oldest first; the last one is the current track.
    private(set) var recentTracks: [RecentTrack] = []
    /// YouTube Music's queue after the current track, covers downloaded ahead of time.
    private(set) var upcomingTracks: [RecentTrack] = []
    /// History, then the current track, then the queue: what the cover flow shows.
    var flowTracks: [RecentTrack] { recentTracks + upcomingTracks }
    var flowCurrentIndex: Int { recentTracks.count - 1 }
    /// A past track picked in the cover flow, whose lyrics are shown instead of the live ones.
    private(set) var browsedTrack: RecentTrack?
    private(set) var browsedLyrics: [LyricLine] = []
    private(set) var isFetchingBrowsed = false
    /// Average artwork color, used to tint the karaoke strip.
    private(set) var artworkColor: NSColor?
    /// 3×3 grid of region colors (row-major, top-left first) for the full-screen mesh background.
    private(set) var artworkPalette: [NSColor] = []
    private(set) var lyrics: [LyricLine] = []
    private(set) var currentIndex: Int?
    /// Which page of a too-long current line the menu bar shows.
    private(set) var menuBarPage = 0
    /// Temporary limit set while icons are hidden, so ♪'s text can't push the toggle
    /// behind the notch (see MenuBarDividerController). Not saved.
    var menuBarLengthCap: Int?
    private var effectiveMenuBarLength: Int { min(menuBarLength, menuBarLengthCap ?? .max) }
    private(set) var lyricsStatus = "—"
    private(set) var isFetchingLyrics = false
    /// false when the lyrics' timestamps were estimated from plain text
    private(set) var lyricsAreSynced = true
    /// A YouTube Music ad is playing; the song is held paused meanwhile.
    private(set) var isAdPlaying = false

    // MARK: Preferences

    static let defaultLyricOffset = 0.2

    /// Seconds the lyrics are held back relative to the reported position
    /// (audio output buffers ahead of what you hear; Bluetooth/AirPlay need more).
    var lyricOffset: Double {
        didSet {
            UserDefaults.standard.set(lyricOffset, forKey: "lyricOffset")
            restartLineTimer()
        }
    }
    /// nil = auto-detect
    var sourceOverride: SourceID? {
        didSet {
            UserDefaults.standard.set(sourceOverride?.rawValue ?? "auto", forKey: "sourceOverride")
            requestPoll()
        }
    }
    var showLyricsInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showLyricsInMenuBar, forKey: "showLyricsInMenuBar") }
    }
    /// Max characters of lyric shown in the menu bar.
    var menuBarLength: Int {
        didSet {
            UserDefaults.standard.set(menuBarLength, forKey: "menuBarLength")
            restartLineTimer()
        }
    }
    var showKaraoke: Bool {
        didSet { UserDefaults.standard.set(showKaraoke, forKey: "showKaraoke") }
    }
    var karaokeFontSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(karaokeFontSize), forKey: "karaokeFontSize") }
    }
    /// Bartender-style hiding of the menu bar icons left of ♪ (see MenuBarDividerController).
    // (Both keep their old UserDefaults keys so existing settings carry over.)
    var iconHidingEnabled: Bool {
        didSet { UserDefaults.standard.set(iconHidingEnabled, forKey: "hideIconsWhilePlaying") }
    }
    /// Whether the ‹ › toggle has the icons hidden; only the toggle changes it.
    var iconsHidden: Bool {
        didSet { UserDefaults.standard.set(iconsHidden, forKey: "iconsHiddenWhenIdle") }
    }
    var notchMode: NotchMode {
        didSet { UserDefaults.standard.set(notchMode.rawValue, forKey: "notchMode") }
    }
    /// How strongly the artwork color tints the karaoke background (0…1).
    var karaokeTint: Double {
        didSet { UserDefaults.standard.set(karaokeTint, forKey: "karaokeTint") }
    }

    /// Whether the full lyrics window is open (kept up to date by its controller).
    var isFullLyricsOpen = false
    /// Whether the full lyrics window shows the cover flow instead of lyrics.
    var showsCoverFlow = false

    // Window actions; set by AppDelegate, which owns the windows.
    @ObservationIgnored var showFullLyrics: () -> Void = {}
    @ObservationIgnored var toggleFullLyrics: () -> Void = {}
    @ObservationIgnored var showSettings: () -> Void = {}
    @ObservationIgnored var resetKaraokePosition: () -> Void = {}

    // MARK: Derived

    static let adLabel = "Ad playing"

    var isPlaying: Bool { snapshot.map { !$0.isPaused } ?? false }
    var currentLine: String? { currentIndex.map { lyrics[$0].text } }
    var nextLine: String? {
        let next = (currentIndex ?? -1) + 1
        return next < lyrics.count ? lyrics[next].text : nil
    }

    /// Text for the status item, or nil to show just the icon.
    var menuBarTitle: String? {
        guard showLyricsInMenuBar, let snapshot else { return nil }
        // While the toggle shows the hidden icons the menu bar is crowded — icons beside
        // the notch end up behind it — so keep the status item down to the ♪ icon.
        if iconHidingEnabled && !iconsHidden { return nil }
        if isAdPlaying { return Self.adLabel }
        if let line = currentLine, !line.isEmpty, !snapshot.isPaused {
            // Long lines are shown page by page while they're sung (see restartLineTimer).
            let pages = LyricPager.pages(line, maxLength: effectiveMenuBarLength)
            return pages[min(menuBarPage, pages.count - 1)]
        }
        let song = snapshot.artist.isEmpty ? snapshot.title : "\(snapshot.title) — \(snapshot.artist)"
        return song.truncated(to: effectiveMenuBarLength)
    }

    // MARK: Private

    private let localPlayer = LocalFilePlayer()
    private let nowPlaying = SystemNowPlayingSource()
    private let sources: [MusicSource]
    private let fetcher: LyricsFetcher

    private var isPolling = false
    private var pollAgain = false
    private var missCount = 0
    private var lastQuery: TrackQuery?
    private var fetchTask: Task<Void, Never>?
    private var upcomingTask: Task<Void, Never>?
    private static let iTunesQueueLookups = 3
    private var lineTimer: Task<Void, Never>?
    private var pollLoop: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// Notification-driven sources only need this to pick up seeks.
    private static let resyncInterval: TimeInterval = 4

    /// Where the Cover Flow history and its covers are kept between launches.
    private let historyDirectory: URL?
    nonisolated static let defaultHistoryDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("com.nopgae.lyrics-overlay/history", isDirectory: true)

    /// Tests pass their own sources, an offline fetcher and no (or a temporary) history folder.
    init(sources: [MusicSource]? = nil, fetcher: LyricsFetcher? = nil,
         historyDirectory: URL? = LyricsModel.defaultHistoryDirectory) {
        self.historyDirectory = historyDirectory
        self.sources = sources ?? [AppleMusicPlayer(), SpotifyPlayer(), YouTubeMusicPlayer(), nowPlaying, localPlayer]
        self.fetcher = fetcher ?? LyricsFetcher(
            cacheDirectory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("com.nopgae.lyrics-overlay/lyrics", isDirectory: true)
        )
        let d = UserDefaults.standard
        lyricOffset = d.object(forKey: "lyricOffset") as? Double ?? Self.defaultLyricOffset
        sourceOverride = d.string(forKey: "sourceOverride").flatMap(SourceID.init(rawValue:))
        showLyricsInMenuBar = d.object(forKey: "showLyricsInMenuBar") as? Bool ?? true
        menuBarLength = d.object(forKey: "menuBarLength") as? Int ?? 40
        showKaraoke = d.object(forKey: "showKaraoke") as? Bool ?? true
        karaokeFontSize = CGFloat(d.object(forKey: "karaokeFontSize") as? Double ?? 30)
        karaokeTint = d.object(forKey: "karaokeTint") as? Double ?? 0.35
        iconHidingEnabled = d.object(forKey: "hideIconsWhilePlaying") as? Bool ?? true
        iconsHidden = d.object(forKey: "iconsHiddenWhenIdle") as? Bool ?? true
        notchMode = d.string(forKey: "notchMode").flatMap(NotchMode.init(rawValue:)) ?? .auto
        loadHistory()
        start()
    }

    private func start() {
        localPlayer.onFinish = { [weak self] in self?.requestPoll() }
        nowPlaying.onChange = { [weak self] in self?.requestPoll() }
        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            observers.append(dnc.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.requestPoll() }
            })
        }
        pollLoop = Task { [weak self] in
            while !Task.isCancelled {
                self?.pollTick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Polling

    private func pollTick() {
        if let s = snapshot, s.source.notifiesChanges,
           Date().timeIntervalSince(s.fetchedAt) < Self.resyncInterval {
            return
        }
        requestPoll()
    }

    /// Starts a poll, or — if one is running — makes it go round once more, so
    /// results never land out of order.
    func requestPoll() {
        if isPolling {
            pollAgain = true
            return
        }
        isPolling = true
        Task {
            repeat {
                pollAgain = false
                apply(await pollSources())
            } while pollAgain
            isPolling = false
        }
    }

    /// An opened local file wins. Otherwise a playing source beats a paused one;
    /// ties go Music → Spotify → YouTube Music (browser) → other apps (system Now Playing).
    private func pollSources() async -> PlaybackSnapshot? {
        if localPlayer.isLoaded {
            return await localPlayer.snapshot()
        }
        if let only = sourceOverride {
            return await sources.first { $0.id == only }?.snapshot()
        }
        var paused: PlaybackSnapshot?
        for source in sources where source.id != .localFile {
            guard let s = await source.snapshot() else { continue }
            // During a YT Music ad the system Now Playing reports the ad: don't fall through to it.
            if !s.isPaused || s.isAd { return s }
            paused = paused ?? s
        }
        return paused
    }

    private func apply(_ new: PlaybackSnapshot?) {
        guard let new else {
            // Tolerate two missed polls so AppleScript/browser hiccups don't drop lyrics.
            missCount += 1
            // The player went away (e.g. its tab closed) mid-ad: nothing is playing, let alone an ad.
            if missCount >= 3 { isAdPlaying = false }
            if missCount >= 3, snapshot != nil {
                snapshot = nil
                currentIndex = nil
                lineTimer?.cancel()
            }
            return
        }
        missCount = 0
        isAdPlaying = new.isAd
        if new.isAd {
            // Hold the song where it was, so the ad never becomes a track (history, lyrics search, cache).
            if var s = snapshot, !s.isPaused {
                s.position += Date().timeIntervalSince(s.fetchedAt)
                s.fetchedAt = Date()
                s.isPaused = true
                snapshot = s
                restartLineTimer()
            }
            return
        }
        let trackChanged = new.trackKey != snapshot?.trackKey
        let artworkChanged = new.artworkURL != snapshot?.artworkURL
        snapshot = new
        if trackChanged {
            trackDidChange(new)
        } else if artworkChanged {
            // YT Music.app sends the new title before the new cover.
            loadArtwork(new, replacingSharp: false)
        }
        restartLineTimer()
    }

    private func trackDidChange(_ s: PlaybackSnapshot) {
        log.info("Track: \(s.playerName, privacy: .public) — \(s.title, privacy: .public) / \(s.artist, privacy: .public) at \(s.position, format: .fixed(precision: 1))s")
        lyrics = []
        currentIndex = nil
        artwork = nil
        // A queued track keeps its identity (and prefetched cover) as it becomes current.
        let queued = upcomingTracks.first { $0.key == s.trackKey }
        upcomingTracks.removeAll { $0.key == s.trackKey }
        recentTracks.removeAll { $0.key == s.trackKey }
        recentTracks.append(queued ?? RecentTrack(title: s.title, artist: s.artist, album: s.album, duration: s.duration))
        if recentTracks.count > Self.recentLimit { recentTracks.removeFirst() }
        saveHistory()
        if let cover = queued?.artwork { artwork = cover }
        // A cover opened ahead of time (Up Next) that starts playing goes back to live, synced lyrics.
        if browsedTrack?.key == s.trackKey { browse(nil) }
        let query = TrackQuery(title: s.title, artist: s.artist, album: s.album, duration: s.duration)
        if s.source == .localFile, let sidecar = localPlayer.sidecarLyrics {
            fetchTask?.cancel()
            lastQuery = query  // Refresh still searches online
            isFetchingLyrics = false
            lyrics = sidecar
            lyricsAreSynced = true
            lyricsStatus = "Local LRC · \(sidecar.count) lines"
        } else {
            fetchLyrics(query)
        }

        loadArtwork(s, replacingSharp: queued?.artwork == nil)
        refreshUpcoming(s)
    }

    // shortcut: the queue is read once per track change, so edits to it mid-song show up at the next song.
    private func refreshUpcoming(_ s: PlaybackSnapshot) {
        upcomingTask?.cancel()
        guard s.source == .youtubeMusic,
              let yt = youTubeMusic else {
            upcomingTracks = []
            return
        }
        let key = s.trackKey
        upcomingTask = Task {
            let items = await yt.upcoming()
            guard snapshot?.trackKey == key else { return }
            let old = upcomingTracks
            upcomingTracks = items.map { item in old.first { $0.key == item.track.key } ?? item.track }
            for (n, item) in items.enumerated() {
                guard !Task.isCancelled else { return }
                guard let i = upcomingTracks.firstIndex(where: { $0.key == item.track.key }),
                      upcomingTracks[i].artwork == nil else { continue }
                // No thumbnail URL (not loaded by the page yet): ask iTunes instead, only for the
                // next few, as its Search API allows ~20 calls a minute and the current cover needs it too.
                var url = item.artworkURL
                if url == nil, n < Self.iTunesQueueLookups {
                    url = await ArtworkFinder.hiResURL(title: item.track.title, artist: item.track.artist,
                                                       duration: item.track.duration)
                }
                let image = await downloadArtwork(url)
                guard snapshot?.trackKey == key,
                      let j = upcomingTracks.firstIndex(where: { $0.key == item.track.key }) else { return }
                upcomingTracks[j].artwork = image
            }
        }
    }

    /// `replacingSharp: false` keeps a high-resolution cover already found for this track.
    private func loadArtwork(_ s: PlaybackSnapshot, replacingSharp: Bool) {
        let source = sources.first { $0.id == s.source }
        let key = s.trackKey
        Task {
            let image = await source?.artwork(for: s)
            guard snapshot?.trackKey == key, replacingSharp || !Self.isSharp(artwork) else { return }
            artwork = image
            // Thumbnails (YT Music.app sends 120 px) look blurry in the full lyrics window.
            if !Self.isSharp(image),
               let url = await ArtworkFinder.hiResURL(title: s.title, artist: s.artist, duration: s.duration),
               let big = await downloadArtwork(url), snapshot?.trackKey == key {
                artwork = big
            }
        }
    }

    #if DEBUG
    func debugSet(recent: [RecentTrack]) { recentTracks = recent }
    #endif

    // MARK: - History on disk

    private struct SavedTrack: Codable {
        var title: String
        var artist: String
        var album: String
        var duration: TimeInterval
    }

    private func loadHistory() {
        guard let dir = historyDirectory,
              let data = try? Data(contentsOf: dir.appendingPathComponent("history.json")),
              let saved = try? JSONDecoder().decode([SavedTrack].self, from: data) else { return }
        recentTracks = saved.suffix(Self.recentLimit).map { t in
            var track = RecentTrack(title: t.title, artist: t.artist, album: t.album, duration: t.duration)
            track.artwork = NSImage(contentsOf: Self.coverFile(track.key, in: dir))
            return track
        }
    }

    /// Writes the list and drops covers of tracks that fell off it.
    private func saveHistory() {
        guard let dir = historyDirectory else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let saved = recentTracks.map { SavedTrack(title: $0.title, artist: $0.artist, album: $0.album, duration: $0.duration) }
        try? JSONEncoder().encode(saved).write(to: dir.appendingPathComponent("history.json"), options: .atomic)
        let keep = Set(recentTracks.map { Self.coverFile($0.key, in: dir).lastPathComponent })
        for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "jpg" && !keep.contains(file.lastPathComponent) {
            try? fm.removeItem(at: file)
        }
        recentTracks.filter { $0.artwork != nil }.forEach { track in
            if !fm.fileExists(atPath: Self.coverFile(track.key, in: dir).path) { saveCover(track) }
        }
    }

    /// Called again when a sharper cover arrives for the same track, which replaces the file.
    private func saveCover(_ track: RecentTrack) {
        guard let dir = historyDirectory, let image = track.artwork,
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? jpeg.write(to: Self.coverFile(track.key, in: dir), options: .atomic)
    }

    static func coverFile(_ key: String, in dir: URL) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash + ".jpg")
    }

    private static func isSharp(_ image: NSImage?) -> Bool {
        (image?.representations.first?.pixelsWide ?? 0) >= 400
    }

    // MARK: - Lyrics

    private func fetchLyrics(_ query: TrackQuery) {
        lastQuery = query
        // Cancelling isn't enough on its own (the fetch may already be done); the
        // query check below drops results for a track that's no longer current.
        fetchTask?.cancel()
        isFetchingLyrics = true
        lyricsStatus = "Searching…"
        fetchTask = Task {
            var result = await fetcher.search(query)
            // Nothing in the lyrics databases: YouTube Music's own lyrics tab, unsynced.
            if result == nil, lastQuery == query, snapshot?.source == .youtubeMusic, let yt = youTubeMusic,
               let lines = await yt.pageLyrics(title: query.title), lastQuery == query {
                let r = LyricsResult(lines: LyricsFetcher.estimateTiming(lines, duration: query.duration),
                                     source: "YouTube Music", synced: false)
                await fetcher.store(query, r)
                result = r
            }
            guard !Task.isCancelled, lastQuery == query else { return }
            isFetchingLyrics = false
            log.info("Lyrics for \(query.title, privacy: .public): \(result.map { "\($0.source) \($0.lines.count) lines" } ?? "none", privacy: .public)")
            if let result {
                lyrics = result.lines
                lyricsAreSynced = result.synced
                lyricsStatus = "\(result.source) · \(result.lines.count) lines" + (result.synced ? "" : " · unsynced")
            } else {
                lyrics = []
                lyricsStatus = "No lyrics found"
            }
            restartLineTimer()
        }
    }

    static let recentLimit = 20

    /// Shows a past track's lyrics (from the disk cache, usually), or nil / the current
    /// track to go back to the live lyrics. Playback isn't touched.
    func browse(_ track: RecentTrack?) {
        guard let track, track.key != snapshot?.trackKey else {
            browsedTrack = nil
            browsedLyrics = []
            return
        }
        browsedTrack = track
        browsedLyrics = []
        isFetchingBrowsed = true
        Task {
            let r = await fetcher.search(TrackQuery(title: track.title, artist: track.artist,
                                                    album: track.album, duration: track.duration))
            guard browsedTrack?.id == track.id else { return }
            browsedLyrics = r?.lines ?? []
            isFetchingBrowsed = false
        }
    }

    func refetchLyrics() {
        guard let q = lastQuery else { return }
        Task {
            await fetcher.forget(q)
            lyrics = []
            currentIndex = nil
            fetchLyrics(q)
        }
    }

    // MARK: - Line timing

    /// Playback position with the lyric offset applied, extrapolated from the last poll.
    func position(at now: Date = Date()) -> TimeInterval {
        guard let s = snapshot else { return 0 }
        let elapsed = s.isPaused ? 0 : now.timeIntervalSince(s.fetchedAt)
        return max(0, s.position + elapsed - lyricOffset)
    }

    /// Sleeps until the next line (or the next menu bar page of a long line) starts
    /// instead of ticking on a fixed interval.
    private func restartLineTimer() {
        lineTimer?.cancel()
        updateLine(at: position())
        guard isPlaying, !lyrics.isEmpty else { return }
        lineTimer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let wake = self.updateLine(at: self.position()) else { return }
                try? await Task.sleep(for: .seconds(max(0.02, wake)))
            }
        }
    }

    /// Sets the current line and menu bar page for `pos`; returns seconds until the
    /// next change, or nil after the last one.
    @discardableResult
    private func updateLine(at pos: TimeInterval) -> TimeInterval? {
        let idx = SyncEngine.index(at: pos, in: lyrics)
        if idx != currentIndex { currentIndex = idx }
        let next = SyncEngine.nextTime(after: idx, in: lyrics)
        guard let idx else {
            if menuBarPage != 0 { menuBarPage = 0 }
            return next.map { $0 - pos }
        }
        let line = lyrics[idx]
        // The last line has no successor; give it until the song ends (or 6 s).
        let end = next ?? max(line.time + 6, snapshot?.duration ?? 0)
        let pageCount = LyricPager.pages(line.text, maxLength: effectiveMenuBarLength).count
        let page = LyricPager.page(at: pos - line.time, duration: end - line.time, count: pageCount)
        if page.index != menuBarPage { menuBarPage = page.index }
        if let pageAt = page.nextPageAt { return line.time + pageAt - pos }
        return next.map { $0 - pos }
    }

    private static let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    /// Mean color of the image, nudged so near-black/white covers still give a usable tint.
    private static func averageColor(_ image: NSImage) -> NSColor? {
        guard let tiff = image.tiffRepresentation, let input = CIImage(data: tiff),
              let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input,
                                                 kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        ciContext.render(output, toBitmap: &px, rowBytes: 4,
                         bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let c = NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        return NSColor(hue: c.hueComponent,
                       saturation: max(c.saturationComponent, 0.35),
                       brightness: min(max(c.brightnessComponent, 0.45), 0.85),
                       alpha: 1)
    }

    /// Averages each cell of a 3×3 grid over the image, then darkens/saturates the
    /// colors so white text stays readable on top.
    private static func gridPalette(_ image: NSImage) -> [NSColor]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: 3, height: 3, bitsPerComponent: 8, bytesPerRow: 12,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 3, height: 3))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return (0..<9).map { i in
            let p = data + i * 4
            let c = NSColor(red: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255, alpha: 1)
            return NSColor(hue: c.hueComponent,
                           saturation: min(1, c.saturationComponent * 1.2 + 0.1),
                           brightness: min(max(c.brightnessComponent * 0.75, 0.18), 0.6),
                           alpha: 1)
        }
    }

    #if DEBUG
    func debugSet(snapshot: PlaybackSnapshot, lyrics: [LyricLine], status: String,
                  artworkColor: NSColor? = nil, palette: [NSColor] = []) {
        // Stop everything that polls, or a real player replaces the demo mid-screenshot.
        pollLoop?.cancel()
        nowPlaying.onChange = nil
        observers.forEach(DistributedNotificationCenter.default().removeObserver)
        observers = []
        isAdPlaying = ProcessInfo.processInfo.environment["LYRICS_AD"] == "1"
        self.snapshot = snapshot
        self.lyrics = lyrics
        lyricsStatus = status
        self.artworkColor = artworkColor
        artworkPalette = palette
        restartLineTimer()
    }
    #endif

    // MARK: - Local files

    func openFilePanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LocalFilePlayer.audioTypes
        panel.message = "Choose a song. A .lrc file with the same name is used for lyrics."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFile(url)
    }

    func openFile(_ url: URL) {
        Task {
            do {
                try await localPlayer.load(url)
                localPlayer.play()
                requestPoll()
            } catch {
                log.error("Couldn't open \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                lyricsStatus = "Couldn't play \(url.lastPathComponent)"
            }
        }
    }

    /// Closes the local file and goes back to watching the music apps.
    func ejectLocalFile() {
        localPlayer.eject()
        requestPoll()
    }

    // MARK: - Transport

    private var activeSource: MusicSource? {
        snapshot.flatMap { s in sources.first { $0.id == s.source } }
    }

    private var youTubeMusic: YouTubeMusicPlayer? {
        sources.first { $0.id == .youtubeMusic } as? YouTubeMusicPlayer
    }

    /// Jumps to a cover-flow track; only YouTube Music (its queue) can do this.
    func play(_ track: RecentTrack) {
        guard track.key != snapshot?.trackKey, snapshot?.source == .youtubeMusic, let yt = youTubeMusic else { return }
        browse(nil)
        Task {
            await yt.play(track)
            requestPoll()
        }
    }

    func playPause() { transport { await $0.playPause() } }
    func next() { transport { await $0.next() } }
    func previous() { transport { await $0.previous() } }
    func seek(to seconds: TimeInterval) { transport { await $0.seek(to: seconds) } }

    private func transport(_ action: @escaping (MusicSource) async -> Void) {
        guard let source = activeSource else { return }
        Task {
            await action(source)
            requestPoll()
        }
    }
}

extension String {
    func truncated(to length: Int) -> String {
        count > length ? String(prefix(length)) + "…" : self
    }
}
