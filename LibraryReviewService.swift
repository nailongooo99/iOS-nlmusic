import Foundation

@MainActor enum LibraryReviewService {
    static func inspect(_ track:Track, settings:Settings) async throws -> (Track,PreferredSource?,Bool) {
        try Task.checkCancellation()
        guard track.platform != .local else { return (track,nil,true) }
        var updated = track
        // First inspect the original platform, then use strictly matching metadata
        // from other sources. Missing duration/artist means no cross-platform substitution.
        let original = try? await Catalog.search(track.platform, "\(track.title) \(track.artist)")
        if let exact = original?.items.first(where:{$0.key==track.key}) {
            if updated.cover.isEmpty { updated.cover = exact.cover }
            if updated.duration==0 { updated.duration = exact.duration }
            if updated.extra=="{}" { updated.extra = exact.extra }
        }
        let available = (try? await SourceService.resolve(updated,quality:settings.quality,sources:settings.sources,lxStore:settings.lxStore,deadline:Date().addingTimeInterval(16))) != nil
        try Task.checkCancellation()
        if available && !updated.cover.isEmpty { return (updated,nil,true) }
        guard updated.duration>0 else { return (updated,nil,available) }
        for platform in Platform.online where platform != updated.platform {
            try Task.checkCancellation()
            guard let result = try? await Catalog.search(platform,"\(updated.title) \(updated.artist)"),
                  let match = result.items.first(where:{TrackMatch.verified(updated,$0)}) else { continue }
            if updated.cover.isEmpty { updated.cover = match.cover }
            if available { if !updated.cover.isEmpty { break }; continue }
            if (try? await SourceService.resolve(match,quality:settings.quality,sources:settings.sources,lxStore:settings.lxStore,deadline:Date().addingTimeInterval(12))) != nil {
                try Task.checkCancellation()
                return (updated,.init(originalKey:track.key,track:match.portable()),true)
            }
        }
        try Task.checkCancellation()
        return (updated,nil,available)
    }
}
