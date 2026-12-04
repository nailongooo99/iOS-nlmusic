import Foundation
import CryptoKit

actor ResourceCache {
    static let shared = ResourceCache()
    struct SavedCollection: Codable, Sendable {
        let tracks:[Track]
        let page:Int
        let more:Bool
        let saved:Date
    }
    enum Kind:String,CaseIterable,Sendable { case collections,lyrics }
    private let base = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("NailongResources",isDirectory:true)
    private let imports = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NailongMusic/ImportedLyrics",isDirectory:true)
    private func name(_ key:String)->String {
        SHA256.hash(data:Data(key.utf8)).map{String(format:"%02x",$0)}.joined()+".json"
    }
    private func folder(_ kind:Kind)->URL { base.appendingPathComponent(kind.rawValue,isDirectory:true) }
    private func path(_ kind:Kind,_ key:String)->URL { folder(kind).appendingPathComponent(name(key)) }
    private func load<T:Decodable>(_ type:T.Type,from url:URL)->T? {
        guard let count = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,count <= 16*1024*1024,
              let bytes=try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode(type,from:bytes)
    }
    private func save<T:Encodable>(_ object:T,to url:URL) throws {
        let data=try JSONEncoder().encode(object)
        guard data.count<=16*1024*1024 else { throw MusicError.message("缓存数据过大") }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
    func collection(_ key:String)->SavedCollection? {
        load(SavedCollection.self,from:path(.collections,key))
    }
    func saveCollection(_ key:String,tracks:[Track],page:Int,more:Bool) {
        try? save(SavedCollection(tracks:tracks.map{$0.portable()},page:page,more:more,saved:Date()),to:path(.collections,key))
        trim(.collections)
    }
    func lyrics(_ key:String)->[LyricLine]? {
        load([LyricLine].self,from:imports.appendingPathComponent(name(key))) ?? load([LyricLine].self,from:path(.lyrics,key))
    }
    func imported(_ key:String)->[LyricLine]? { load([LyricLine].self,from:imports.appendingPathComponent(name(key))) }
    func saveLyrics(_ key:String,lines:[LyricLine],userImported:Bool=false) throws {
        guard !lines.isEmpty else { return }
        try save(lines,to:userImported ? imports.appendingPathComponent(name(key)) : path(.lyrics,key))
        if !userImported { trim(.lyrics) }
    }
    private func files(_ kind:Kind)->[(URL,Int64,Date)] {
        let urls=(try? FileManager.default.contentsOfDirectory(at:folder(kind),includingPropertiesForKeys:[.fileSizeKey,.contentModificationDateKey],options:[.skipsHiddenFiles])) ?? []
        return urls.compactMap { url in
            guard let r=try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey]) else { return nil }
            return (url,Int64(r.fileSize ?? 0),r.contentModificationDate ?? .distantPast)
        }
    }
    private func trim(_ kind:Kind) {
        var rows=files(kind).sorted{$0.2<$1.2}, size=rows.reduce(Int64(0)){$0+$1.1}
        let cap:Int64=kind == .collections ? 64*1024*1024 : 32*1024*1024
        while size>cap || rows.count>400 {
            guard !rows.isEmpty else { break }
            let row=rows.removeFirst(); try? FileManager.default.removeItem(at:row.0); size-=row.1
        }
    }
    func bytes(_ kind:Kind)->Int64 { files(kind).reduce(0){$0+$1.1} }
    func clear(_ kind:Kind) throws {
        let dir=folder(kind)
        if FileManager.default.fileExists(atPath:dir.path) { try FileManager.default.removeItem(at:dir) }
    }
}
