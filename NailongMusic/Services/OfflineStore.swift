import Foundation
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct OfflineEntry: Codable, Identifiable, Sendable {
    let track: Track
    let filename: String
    let bytes: Int64
    let created: Date
    var requestedQuality:String? = nil
    var sourceName:String? = nil
    var id: String { track.key }
}

// URLSession owns temporary download files. The delegate imposes a size limit
// before they enter the persistent audio store. No credentials or DRM bypass.
private final class OfflineTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let maxBytes: Int64 = 256 * 1024 * 1024
    let report: @Sendable (Double) -> Void
    init(report:@escaping @Sendable (Double)->Void) { self.report = report }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        if totalBytesWritten > Self.maxBytes || totalBytesExpectedToWrite > Self.maxBytes { downloadTask.cancel(); return }
        if totalBytesExpectedToWrite > 0 { report(min(1,Double(totalBytesWritten)/Double(totalBytesExpectedToWrite))) }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        // Redirects are explicitly validated by the caller, not followed automatically.
        completionHandler(nil)
    }
}
@MainActor final class OfflineStore: ObservableObject {
    @Published private(set) var entries:[OfflineEntry] = []
    @Published private(set) var active: Track?
    @Published private(set) var progress: Double = 0
    @Published var notice = ""
    private var job: Task<Void,Never>?
    private var generation = UUID()
    private var readFailed = false
    private let directory:URL
    private let index:URL
    init(base:URL) {
        directory = base.appendingPathComponent("Offline",isDirectory:true)
        index = base.appendingPathComponent("offline.json")
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            var folder = directory
            var flags = URLResourceValues(); flags.isExcludedFromBackup = true
            try? folder.setResourceValues(flags)
            if FileManager.default.fileExists(atPath:index.path) {
                entries = try JSONDecoder().decode([OfflineEntry].self,from:Data(contentsOf:index))
            }
        } catch { readFailed = true; notice = "离线索引读取失败，原文件已保留：\(error.localizedDescription)" }
    }
    var bytes:Int64 { entries.reduce(0){$0+$1.bytes} }
    private func file(_ entry:OfflineEntry)->URL? {
        guard entry.filename == URL(fileURLWithPath:entry.filename).lastPathComponent,
              !entry.filename.isEmpty else { return nil }
        return directory.appendingPathComponent(entry.filename)
    }
    func url(_ track:Track)->URL? {
        guard let entry = entries.first(where:{$0.id == track.key}),let path = file(entry),
              FileManager.default.fileExists(atPath:path.path) else { return nil }
        return path
    }
    private func commit(_ rows:[OfflineEntry]) throws {
        guard !readFailed else { throw MusicError.message("离线索引损坏，已停止写入以保护原文件") }
        try JSONEncoder().encode(rows).write(to:index,options:.atomic)
        entries = rows
    }
    func remove(_ entry:OfflineEntry) {
        do {
            try commit(entries.filter{$0.id != entry.id})
            if let path = file(entry),FileManager.default.fileExists(atPath:path.path) {
                try FileManager.default.removeItem(at:path)
            }
            notice = "已移除离线副本"
        } catch { notice = error.localizedDescription }
    }
    func cancel() {
        // Keep the task slot until cancellation has actually unwound.
        job?.cancel()
        if active != nil { notice = "正在取消…" }
    }
    func start(_ track:Track,settings:Settings) {
        guard job == nil else { notice = "请先结束当前下载"; return }
        guard !readFailed else { notice = "离线索引无法读取"; return }
        guard url(track) == nil else { notice = "该歌曲已有离线副本"; return }
        guard track.platform != .local || track.playableUri.hasPrefix("https://") else {
            notice = "已导入的本地文件不需要下载"; return
        }
        let ticket = UUID(); generation = ticket
        active = track; progress = 0; notice = "正在解析授权地址…"
        job = Task { [weak self] in
            guard let self else { return }
            defer { self.active = nil; self.job = nil }
            do {
                let qualities=DownloadQuality.candidates(settings.downloadQuality,allowLower:settings.downloadLower)
                let pinned=try await DownloadResolver.select(track,settings:settings)
                let attempts=track.platform == .local ? ["direct"] : qualities
                var last="没有可用下载音质"
                var rejected=Set<String>()
                for (index,quality) in attempts.enumerated() {
                    try Task.checkCancellation()
                    self.progress=0; self.notice="\(pinned.title) · \(quality) · \(index+1)/\(attempts.count)"
                    do {
                        let remote=try await DownloadResolver.address(pinned,track:track,quality:quality)
                        guard rejected.insert(remote.absoluteString).inserted else { throw MusicError.message("音源返回已尝试的地址") }
                        let entry=try await self.transfer(remote,track:track,quality:quality,source:pinned.title,ticket:ticket)
                        let previous=self.entries.first(where:{$0.id==track.key})
                        do {
                            try Task.checkCancellation()
                            try self.commit(self.entries.filter{$0.id != track.key}+[entry])
                        } catch {
                            if let file=self.file(entry) {try? FileManager.default.removeItem(at:file)}
                            throw DownloadStop.message(error.localizedDescription)
                        }
                        if let previous,let old=self.file(previous) {try? FileManager.default.removeItem(at:old)}
                        self.progress=1; self.notice="已保存离线副本 · \(quality)（请求档位）"
                        return
                    } catch is CancellationError { throw CancellationError() }
                    catch let stop as DownloadStop { throw stop }
                    catch let network as URLError where network.code == .cancelled { throw network }
                    catch { last=error.localizedDescription }
                }
                throw MusicError.message(last)
            } catch {
                self.notice=Task.isCancelled ? "已取消下载" : error.localizedDescription
            }
        }
    }
    private func transfer(_ remote:URL,track:Track,quality:String,source:String,ticket:UUID) async throws -> OfflineEntry {
        try Task.checkCancellation()
                let transfer = OfflineTransfer { [weak self] value in
                    Task { @MainActor in
                        guard let self,self.generation == ticket,self.active != nil else { return }
                        self.progress = value
                    }
                }
                let config = URLSessionConfiguration.ephemeral
                config.httpShouldSetCookies = false; config.httpCookieStorage = nil
                config.urlCredentialStorage = nil; config.timeoutIntervalForRequest = 30
                config.timeoutIntervalForResource = 600
                let session = URLSession(configuration:config,delegate:transfer,delegateQueue:nil)
                defer { session.invalidateAndCancel() }
                var target = remote
                var completed: (URL,HTTPURLResponse)?
                for attempt in 0...4 {
                    try Task.checkCancellation()
                    let checked = try await LXNetwork.checked(target.absoluteString)
                    let (temp,response) = try await session.download(for:URLRequest(url:checked),delegate:transfer)
                    guard let http = response as? HTTPURLResponse else {
                        try? FileManager.default.removeItem(at:temp); throw MusicError.message("不是有效的 HTTP 音频响应")
                    }
                    if [301,302,303,307,308].contains(http.statusCode) {
                        try? FileManager.default.removeItem(at:temp)
                        guard attempt < 4,let link = http.value(forHTTPHeaderField:"Location"),
                              let next = URL(string:link,relativeTo:checked)?.absoluteURL else {
                            throw MusicError.message("下载链接跳转失败")
                        }
                        target = next; continue
                    }
                    completed = (temp,http); break
                }
                guard let (temp,http) = completed else { throw MusicError.message("下载未完成") }
                defer { try? FileManager.default.removeItem(at:temp) }
                try Task.checkCancellation()
                if http.statusCode==429 { throw DownloadStop.message("服务器限流 HTTP 429，停止任务") }
                guard http.statusCode == 200,http.url?.scheme == "https" else {
                    throw MusicError.message("不接受非完整或非 HTTPS 音频响应（HTTP \(http.statusCode)）")
                }
                let size = Int64(try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
                guard size > 0,size <= OfflineTransfer.maxBytes else { throw MusicError.message("音频文件为空或超过 256 MiB") }
                let mime = http.mimeType?.lowercased() ?? ""
                let allowed = Set(["mp3","m4a","aac","flac","wav","aiff","aif","caf","alac","mp4"])
                let ext = http.url?.pathExtension.lowercased() ?? ""
                let hint = UTType(mimeType:mime)?.preferredFilenameExtension?.lowercased() ?? ""
                let suffix = allowed.contains(ext) ? ext : (allowed.contains(hint) ? hint : "")
                guard !suffix.isEmpty, !mime.contains("mpegurl"), !mime.contains("html"), !mime.contains("json") else {
                    throw MusicError.message("仅支持完整音频文件，不支持 HLS、网页或流媒体清单")
                }
                let filename = UUID().uuidString+"."+suffix
                let destination = self.directory.appendingPathComponent(filename)
                do { try FileManager.default.moveItem(at:temp,to:destination) }
                catch { throw DownloadStop.message("本地写入失败：\(error.localizedDescription)") }
                do {
                    let asset = AVURLAsset(url:destination)
                    let playable = try await asset.load(.isPlayable)
                    let protected = try await asset.load(.hasProtectedContent)
                    let audio = try await asset.loadTracks(withMediaType:.audio)
                    let duration = try await asset.load(.duration).seconds
                    try Task.checkCancellation()
                    guard playable,!protected,!audio.isEmpty,duration.isFinite,duration>0 else {
                        throw MusicError.message("系统无法播放此文件、文件受保护或缺少音频")
                    }
                    if track.duration>0, duration < Double(track.duration)/1000 - max(3,Double(track.duration)/1000*0.05) {
                        throw MusicError.message("音频时长明显短于歌曲，拒绝试听片段")
                    }
                    if ["flac","flac24bit"].contains(quality), !Self.looksLikeFLAC(destination) {
                        throw MusicError.message("请求 FLAC 但返回文件不含 FLAC 容器头")
                    }
                    return OfflineEntry(track:track.portable(),filename:filename,bytes:size,created:Date(),requestedQuality:quality,sourceName:source)
                } catch {
                    try? FileManager.default.removeItem(at:destination); throw error
                }
    }
    private static func looksLikeFLAC(_ url:URL)->Bool {
        guard let handle=try? FileHandle(forReadingFrom:url) else {return false}
        defer {try? handle.close()}
        guard let header=try? handle.read(upToCount:10),header.count>=4 else {return false}
        if header.prefix(4)==Data("fLaC".utf8) {return true}
        guard header.count==10,header.prefix(3)==Data("ID3".utf8) else {return false}
        let size=header[6...9].reduce(UInt64(0)){($0<<7)|UInt64($1&0x7f)}
        guard size<=16*1024*1024 else {return false}
        do {
            try handle.seek(toOffset:10+size)
            return try handle.read(upToCount:4)==Data("fLaC".utf8)
        } catch {return false}
    }
}
