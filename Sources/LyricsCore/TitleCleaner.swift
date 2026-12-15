import Foundation

/// Strips video-title noise YouTube Music adds that lyric databases don't have.
public enum TitleCleaner {
    private static let noise = try! NSRegularExpression(
        pattern: #"\s*[\(\[](?:official\s*(?:music\s*)?(?:video|audio|mv|visualizer)|lyric(?:s)?(?:\s*video)?|m/?v|audio|visualizer|hd|4k|remaster(?:ed)?(?:\s*\d{4})?)[\)\]]"#,
        options: .caseInsensitive
    )
    private static let feat = try! NSRegularExpression(
        pattern: #"\s*[\(\[]?\s*(?:feat\.?|ft\.?|featuring)\s+[^\)\]]*[\)\]]?"#,
        options: .caseInsensitive
    )

    public static func title(_ title: String) -> String {
        var t = replace(noise, in: title)
        t = replace(feat, in: t)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—"))
        return t.isEmpty ? title : t
    }

    public static func artist(_ artist: String) -> String {
        artist.replacingOccurrences(of: #"\s*-\s*Topic$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// "MASHONDA - Love Changes" uploaded by someone else: the artist is in the title. Nil when
    /// there is no " - " or the part after it is a version note ("Yesterday - Remastered 2009").
    public static func splitArtist(_ title: String) -> (artist: String, title: String)? {
        let t = Self.title(title)
        guard let r = t.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) else { return nil }
        let artist = t[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        let song = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, !song.isEmpty,
              song.range(of: versionNote, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return (artist, song)
    }

    private static let versionNote =
        #"^(?:\d{4}\s+)?(?:remaster|live|.*\bversion\b|.*\bmix\b|.*\bedit\b|acoustic|demo|mono|stereo|instrumental|from\b)"#

    private static func replace(_ re: NSRegularExpression, in s: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
    }
}
