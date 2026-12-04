import Foundation
import AVFoundation
import CryptoKit

enum LocalImport {
    static let extensions = Set(["mp3","m4a","aac","flac","wav","aiff","aif","caf","alac","mp4"])
    static let maxFiles = 2000
    static let maxBytes:Int64 = 512 * 1024 * 1024
    static func files(in root:URL) throws -> [URL] {
        let keys:Set<URLResourceKey> = [.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
        let meta = try root.resourceValues(forKeys:keys)
        if meta.isDirectory != true { return [root] }
        guard let enumerator = FileManager.default.enumerator(at:root,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles,.skipsPackageDescendants]) else {
            throw MusicError.message("无法读取文件夹")
        }
        var result:[URL] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let item = try? url.resourceValues(forKeys:keys)
            if item?.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if item?.isRegularFile == true,extensions.contains(url.pathExtension.lowercased()) {
                result.append(url)
                if result.count >= maxFiles { break }
            }
        }
        return result
    }
    static func copy(_ source:URL,to directory:URL,known:Set<String>) async throws -> Track? {
        let meta = try source.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard meta.isRegularFile == true,meta.isSymbolicLink != true,
              extensions.contains(source.pathExtension.lowercased()),
              let size = meta.fileSize,size > 0,Int64(size)<=maxBytes else {
            throw MusicError.message("不支持的文件、链接或大于 512 MiB 的音频")
        }
        let id = UUID().uuidString, filename = id+"."+source.pathExtension.lowercased()
        let target = directory.appendingPathComponent(filename)
        try FileManager.default.copyItem(at:source,to:target)
        do {
            let handle = try FileHandle(forReadingFrom:target); defer { try? handle.close() }
            var hash = SHA256()
            while let chunk = try handle.read(upToCount:256*1024),!chunk.isEmpty {
                try Task.checkCancellation()
                hash.update(data:chunk)
            }
            let digest = hash.finalize().map { String(format:"%02x",$0) }.joined()
            if known.contains(digest) { try FileManager.default.removeItem(at:target); return nil }
            let asset = AVURLAsset(url:target)
            let playable = try await asset.load(.isPlayable)
            let protected = try await asset.load(.hasProtectedContent)
            let audio = try await asset.loadTracks(withMediaType:.audio)
            guard playable,!protected,!audio.isEmpty else { throw MusicError.message("无法播放或音频受保护") }
            let duration = try await asset.load(.duration).seconds
            let meta = (try? await asset.load(.commonMetadata)) ?? []
            var title = source.deletingPathExtension().lastPathComponent,artist = "本地文件"
            if let item = AVMetadataItem.metadataItems(from:meta,filteredByIdentifier:.commonIdentifierTitle).first,
               let value = try? await item.load(.stringValue),!value.isEmpty { title=value }
            if let item = AVMetadataItem.metadataItems(from:meta,filteredByIdentifier:.commonIdentifierArtist).first,
               let value = try? await item.load(.stringValue),!value.isEmpty { artist=value }
            let ms = duration.isFinite && duration > 0 ? Int64(min(86400000,duration*1000)) : 0
            let extra = "{\"localSHA256\":\"\(digest)\"}"
            try Task.checkCancellation()
            return Track(id:id,title:String(title.prefix(2048)),artist:String(artist.prefix(2048)),platform:.local,playableUri:filename,duration:ms,extra:extra)
        } catch { try? FileManager.default.removeItem(at:target); throw error }
    }
}
