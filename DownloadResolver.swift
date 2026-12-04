import Foundation

@MainActor enum DownloadResolver {
    enum Pinned {
        case lx(LXSource)
        case json(SourceConfiguration)
        case direct(URL)
        var title:String {
            switch self { case .lx(let s):return s.name; case .json(let s):return s.name; case .direct:return "授权直链" }
        }
    }
    static func select(_ track:Track,settings:Settings) async throws -> Pinned {
        if track.platform == .local { return .direct(try await LXNetwork.checked(track.playableUri)) }
        let wanted=Set(DownloadQuality.candidates(settings.downloadQuality,allowLower:settings.downloadLower))
        if let source=settings.lxStore.sources.first(where:{
            $0.enabled && !wanted.isDisjoint(with:$0.supported[track.platform.rawValue] ?? [])
        }) { return .lx(source) }
        if let source=settings.sources.first { return .json(source) }
        throw MusicError.message("下载需要已导入且启用的授权 LX 脚本或 JSON 音源；仅启用云索引不自动下载。")
    }
    static func address(_ pinned:Pinned,track:Track,quality:String) async throws -> URL {
        switch pinned {
        case .direct(let url): return url
        case .lx(let source):
            let runtime=LXRuntime(); defer { runtime.close() }
            let support=try await runtime.initialize(source)
            guard support[track.platform.rawValue]?.contains(quality)==true else {
                throw MusicError.message("固定音源未声明 \(quality)")
            }
            let raw=try await runtime.resolve(track,quality:quality)
            return try await LXNetwork.checked(raw)
        case .json(let source):
            let payload:JSON=["platform":track.platform.rawValue,"id":track.id,"title":track.title,"artist":track.artist,"quality":quality,"metadata":track.metadata]
            let reply=try await LXNetwork.fetch(source.endpoint,method:"POST",headers:["Content-Type":"application/json"],body:try JSONSerialization.data(withJSONObject:payload),timeout:15,maxBytes:2*1024*1024)
            if reply.status==429 { throw DownloadStop.message("服务器限流 HTTP 429，停止任务") }
            guard (200..<300).contains(reply.status),
                  let object=try JSONSerialization.jsonObject(with:reply.data) as? JSON,
                  let raw=object["url"] as? String else { throw MusicError.message("音源未返回该档位的授权地址") }
            return try await LXNetwork.checked(raw)
        }
    }
}
enum DownloadStop: LocalizedError {
    case message(String)
    var errorDescription:String? { if case .message(let s)=self {return s};return nil }
}
