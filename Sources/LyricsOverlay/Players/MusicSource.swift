import AppKit

enum SourceID: String, CaseIterable, Identifiable {
    // Raw values match the preference values written by the Python version.
    case appleMusic = "music_app"
    case spotify = "spotify"
    case youtubeMusic = "youtube_music"
    case localFile = "local_file"
    case systemNowPlaying = "now_playing"

    var id: String { rawValue }

    /// Players offered in the source pickers (a local file is opened explicitly instead).
    static let pickable: [SourceID] = [.appleMusic, .spotify, .youtubeMusic, .systemNowPlaying]

    var displayName: String {
        switch self {
        case .appleMusic: "Music"
        case .spotify: "Spotify"
        case .youtubeMusic: "YouTube Music"
        case .localFile: "Local File"
        case .systemNowPlaying: "Other Apps"
        }
    }

    var shortName: String {
        switch self {
        case .youtubeMusic: "YouTube"
        case .systemNowPlaying: "Other"
        default: displayName
        }
    }

    /// Music.app and Spotify post a distributed notification on every play, pause
    /// and track change; browsers don't.
    /// (A local file is played in-process, so its position never drifts either.)
    var notifiesChanges: Bool { self != .youtubeMusic }
}

struct PlaybackSnapshot: Equatable {
    var source: SourceID
    var title: String
    var artist: String
    var album: String
    var position: TimeInterval     // seconds, as reported at `fetchedAt`
    var duration: TimeInterval     // seconds, 0 if unknown
    var isPaused: Bool
    var fetchedAt: Date
    var artworkURL: URL?
    /// Name of the app actually playing, when the source covers several (system Now Playing).
    var appName: String? = nil
    /// An ad is playing (YouTube Music): keep the song that was playing, frozen.
    var isAd = false

    var playerName: String { appName ?? source.displayName }

    var trackKey: String { "\(title)\u{1}\(artist)" }
}

/// Main-actor bound: sources keep state (latest helper line, loaded file) that the
/// main thread writes while polls read it.
@MainActor
protocol MusicSource: AnyObject {
    var id: SourceID { get }
    /// nil when the player isn't running or has nothing loaded.
    func snapshot() async -> PlaybackSnapshot?
    func artwork(for snapshot: PlaybackSnapshot) async -> NSImage?
    func playPause() async
    func next() async
    func previous() async
    func seek(to seconds: TimeInterval) async
}

func downloadArtwork(_ url: URL?) async -> NSImage? {
    guard let url, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
    return NSImage(data: data)
}

func isRunning(_ bundleID: String) -> Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
}

/// Music.app and Spotify share the same scripting vocabulary for what we need.
class ScriptablePlayer: MusicSource {
    let id: SourceID
    let bundleID: String
    /// Spotify reports duration in milliseconds, Music in seconds.
    let durationScale: Double

    init(id: SourceID, bundleID: String, durationScale: Double) {
        self.id = id
        self.bundleID = bundleID
        self.durationScale = durationScale
    }

    var tell: String { "tell application id \(appleScriptLiteral(bundleID))" }

    /// Extra track property returned as the 7th list item (artwork URL for Spotify).
    var extraProperty: String { "\"\"" }

    func snapshot() async -> PlaybackSnapshot? {
        // Checked in Swift first: scripting a closed app would launch it.
        guard isRunning(bundleID) else { return nil }
        let start = Date()
        guard let d = await AppleScriptRunner.shared.run(snapshotScript), d.numberOfItems >= 7 else { return nil }
        return PlaybackSnapshot(
            source: id,
            title: d.string(2),
            artist: d.string(3),
            album: d.string(4),
            position: d.double(5),
            duration: d.double(6) / durationScale,
            isPaused: d.string(1) == "paused",
            fetchedAt: start.addingTimeInterval(Date().timeIntervalSince(start) / 2),
            artworkURL: URL(string: d.string(7))
        )
    }

    /// (`st` would be shorter, but Music's dictionary claims it and the script then doesn't compile.)
    var snapshotScript: String {
        """
        if application id \(appleScriptLiteral(bundleID)) is not running then return {}
        \(tell)
            set curState to player state
            if curState is not playing and curState is not paused then return {}
            set t to current track
            return {curState as string, name of t, artist of t, album of t, player position, duration of t, \(extraProperty)}
        end tell
        """
    }

    func artwork(for snapshot: PlaybackSnapshot) async -> NSImage? {
        await downloadArtwork(snapshot.artworkURL)
    }

    func playPause() async { _ = await AppleScriptRunner.shared.run("\(tell) to playpause") }
    func next() async { _ = await AppleScriptRunner.shared.run("\(tell) to next track") }
    func previous() async { _ = await AppleScriptRunner.shared.run("\(tell) to previous track") }
    func seek(to seconds: TimeInterval) async {
        _ = await AppleScriptRunner.shared.run("\(tell) to set player position to \(seconds)", cache: false)
    }
}

final class AppleMusicPlayer: ScriptablePlayer {
    init() { super.init(id: .appleMusic, bundleID: "com.apple.Music", durationScale: 1) }

    override func artwork(for snapshot: PlaybackSnapshot) async -> NSImage? {
        let d = await AppleScriptRunner.shared.run("\(tell) to get data of artwork 1 of current track")
        return d.flatMap { NSImage(data: $0.data) }
    }
}

final class SpotifyPlayer: ScriptablePlayer {
    init() { super.init(id: .spotify, bundleID: "com.spotify.client", durationScale: 1000) }
    override var extraProperty: String { "artwork url of t" }
}

/// One entry of the cover flow's play history.
struct RecentTrack: Identifiable {
    let id = UUID()
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artwork: NSImage?

    var key: String { "\(title)\u{1}\(artist)" }
}
