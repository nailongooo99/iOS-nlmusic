import Foundation

enum PlaylistLinkPolicy {
    private static let domains: [(String, Platform)] = [
        ("music.163.com", .wy), ("y.qq.com", .tx), ("kugou.com", .kg),
        ("kuwo.cn", .kw), ("migu.cn", .mg)
    ]
    static func platform(_ host: String) -> Platform? {
        let h = host.lowercased()
        return domains.first { h == $0.0 || h.hasSuffix("." + $0.0) }?.1
    }
    static func trusted(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4096, var c = URLComponents(string: raw),
              let host = c.host?.lowercased(), c.user == nil, c.password == nil,
              c.port == nil || c.port == 443 else { return nil }
        let short = ["url.cn", "163cn.tv", "c.migu.cn"].contains(host)
        if c.scheme?.lowercased() == "http", short, c.port == nil { c.scheme = "https" }
        guard c.scheme?.lowercased() == "https",
              platform(host) != nil || short else { return nil }
        return c.url
    }
    static func candidates(_ text: String) -> [URL] {
        guard text.utf8.count <= 8192 else { return [] }
        let clean = text.replacingOccurrences(of: "\\&", with: "&")
            .replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
        let regex = try! NSRegularExpression(pattern: #"https?://[^\s<>"“”‘’'()\[\]（）【】]+"#, options: .caseInsensitive)
        return regex.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).compactMap {
            Range($0.range, in: clean).flatMap { trusted(String(clean[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "。，、,;；*"))) }
        }
    }
    static func numeric(_ id: String) -> Bool {
        id.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil && id.contains { $0 != "0" }
    }
    static func parse(_ input: String, fallback: Platform) -> MusicCollection? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback != .local, numeric(text) { return make(text, fallback) }
        for url in candidates(text) {
            guard let p = url.host.flatMap(platform), let original = URLComponents(url:url,resolvingAgainstBaseURL:false) else { continue }
            var route = original
            if let fragment = original.fragment, fragment.hasPrefix("/"), let parsed = URLComponents(string:fragment) { route = parsed }
            let path = route.path.lowercased()
            let playlistRoute = ["playlist","songlist","playsquare","special","/plist/","/taoge","/diss"].contains { path.contains($0) }
            guard playlistRoute else { continue }
            let keys = Set(["id","disstid","dissid","pid","playlistid","specialid"])
            if let id = route.queryItems?.first(where:{ keys.contains($0.name.lowercased()) && numeric($0.value ?? "") })?.value {
                return make(id,p)
            }
            let pattern = #"/(?:playlist|playlist_detail|playsquare|single|special|songlist|plist/list)/([0-9]{1,20})(?:\\.html)?(?:/|$)"#
            if let m = try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
               let hit = m.firstMatch(in:path,range:NSRange(path.startIndex...,in:path)),
               let r = Range(hit.range(at:1),in:path), numeric(String(path[r])) { return make(String(path[r]),p) }
        }
        return nil
    }
    private static func make(_ id: String, _ p: Platform) -> MusicCollection {
        MusicCollection(id: id, name: "导入歌单 \(id)", platform: p)
    }
}

enum LyricSweep {
    static func fraction(_ word: LyricWord, at time: Double) -> Double {
        guard time.isFinite else { return 0 }
        if word.end <= word.start { return time >= word.start ? 1 : 0 }
        return min(1, max(0, (time - word.start) / (word.end - word.start)))
    }
    // Each cluster gets a continuous opacity ramp; preserves grapheme clusters.
    static func clusters(_ word: LyricWord, at time: Double) -> [(String, Double)] {
        let chars = Array(word.text)
        let progress = fraction(word, at: time) * Double(chars.count)
        return chars.enumerated().map { (String($0.element), min(1, max(0, progress - Double($0.offset)))) }
    }
}

struct LibraryReview: Sendable {
    var replacements: [String: Track] = [:]
    var checked = 0
    var unresolved = 0
    var duplicates = 0
    var preferred: [PreferredSource] = []
    var availableKeys: Set<String> = []
    func apply(_ backup: inout LibraryBackup, merge: Bool) {
        func updated(_ list: [Track]) -> [Track] {
            var result: [Track] = []
            for old in list {
                let track = replacements[old.key] ?? old
                if result.contains(where: { $0.key == track.key || (merge && availableKeys.contains($0.key) && availableKeys.contains(track.key) && TrackMatch.verified($0, track)) }) { continue }
                result.append(track)
            }
            return result
        }
        backup.favorites = updated(backup.favorites)
        backup.recent = updated(backup.recent)
        backup.localPlaylists = backup.localPlaylists?.map {
            PlaylistSnapshot(collection: $0.collection, tracks: updated($0.tracks))
        }
        var prefs = backup.preferredSources ?? []
        for p in preferred {
            prefs.removeAll { $0.originalKey == p.originalKey }
            prefs.insert(p, at: 0)
        }
        backup.preferredSources = Array(prefs.prefix(2000))
    }
}

enum DownloadQuality: String, CaseIterable, Identifiable, Sendable {
    case master, atmos_plus, atmos, flac24bit, flac, high = "320k", standard = "128k"
    var id:String { rawValue }
    var label:String {
        switch self {
        case .master:return "臻品母带"
        case .atmos_plus:return "臻品音质 2.0"
        case .atmos:return "臻品音质"
        case .flac24bit:return "Hi-Res 无损"
        case .flac:return "FLAC 无损"
        case .high:return "320k 高品质"
        case .standard:return "128k 标准"
        }
    }
    static func candidates(_ raw:String,allowLower:Bool)->[String] {
        let value=Self(rawValue:raw) ?? .high
        guard allowLower,let i=allCases.firstIndex(of:value) else { return [value.rawValue] }
        return allCases[i...].map(\.rawValue)
    }
}
enum LyricAppearance {
    static func fontSize(_ raw:Double)->Double { raw.isFinite ? max(1,min(200,raw)) : 30 }
    static func rgb(_ raw:String)->(Double,Double,Double)? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"#",with:"")
        guard value.range(of:#"^[0-9a-fA-F]{6}$"#,options:.regularExpression) != nil,let n=UInt32(value,radix:16) else { return nil }
        return (Double((n>>16)&255)/255,Double((n>>8)&255)/255,Double(n&255)/255)
    }
}
