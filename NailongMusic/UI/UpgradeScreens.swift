import SwiftUI

struct OfflineScreen: View {
    @EnvironmentObject var player:Player
    @ObservedObject var store:OfflineStore
    @State private var selected:OfflineEntry?
    var body:some View {
        List {
            Section("下载任务") {
                if let active=store.active {
                    Text(active.title).font(.headline)
                    ProgressView(value:store.progress)
                    Text("\(Int(store.progress*100))%").font(.caption).monospacedDigit()
                    Button("取消下载",role:.cancel) { store.cancel() }
                }
                if !store.notice.isEmpty { Text(store.notice).font(.caption).foregroundStyle(.secondary) }
                if store.active==nil && store.notice.isEmpty {
                    Text("从歌曲菜单选择「保存离线副本」。").foregroundStyle(.secondary)
                }
            }
            Section("已下载 · \(ByteCountFormatter.string(fromByteCount:store.bytes,countStyle:.file))") {
                if store.entries.isEmpty { EmptyMessage(title:"暂无离线音乐",detail:"授权音频下载后可在无网络时播放。",symbol:"arrow.down.circle") }
                Button("播放全部") {
                    let tracks=store.entries.map(\.track)
                    if let first=tracks.first { player.play(first,in:tracks) }
                }.disabled(store.entries.isEmpty)
                ForEach(store.entries) { entry in
                    VStack(alignment:.leading) {
                        TrackRow(track:entry.track,context:store.entries.map(\.track))
                        Text("\(entry.requestedQuality ?? "未记录") · \(ByteCountFormatter.string(fromByteCount:entry.bytes,countStyle:.file))").font(.caption2).foregroundStyle(.secondary)
                    }
                        .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                            Button(role:.destructive) { selected=entry } label: { Label("删除副本",systemImage:"trash") }
                        }
                }
            }
            Text("下载需要保持应用可执行，系统挂起或终止应用时可能中断。删除副本不会删除收藏。单文件上限 256 MiB。").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("离线音乐").scrollChrome()
            .confirmationDialog("删除该离线音频？",isPresented:Binding(get:{selected != nil},set:{if !$0 {selected=nil}}),titleVisibility:.visible) {
                Button("删除",role:.destructive) { if let selected { store.remove(selected) }; selected=nil }
                Button("取消",role:.cancel) { selected=nil }
            }
    }
}

struct LibraryReviewScreen: View {
    @EnvironmentObject var library:Library
    @EnvironmentObject var settings:Settings
    @State private var includeRemote = true
    @State private var job:Task<Void,Never>?
    @State private var report:LibraryReview?
    @State private var status=""
    @State private var confirmMerge=false
    @State private var applied=false
    var body:some View {
        Form {
            Section("检查范围") {
                Toggle("同时检查收藏的公开歌单",isOn:$includeRemote).disabled(job != nil)
                Text("检查本地歌单、收藏和最近播放中的在线歌曲；先检查原平台，再严格匹配歌名、歌手、时长和版本。只检测音源是否返回地址，不保证真实播放或下载权限。").font(.footnote).foregroundStyle(.secondary)
                if job == nil { Button("开始检查") { start() } }
                else { ProgressView(); Button("停止检查",role:.cancel) { job?.cancel() } }
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            if let report {
                Section("检查结果") {
                    LabeledContent("已检查",value:"\(report.checked)")
                    LabeledContent("未解析",value:"\(report.unresolved)")
                    LabeledContent("资料补齐",value:"\(report.replacements.count)")
                    LabeledContent("备选音源",value:"\(report.preferred.count)")
                    LabeledContent("候选重复记录",value:"\(report.duplicates)")
                    ForEach(Array(report.preferred.prefix(15)),id:\.originalKey) { source in
                        VStack(alignment:.leading) {
                            Text(source.track.title)
                            Text("\(source.track.artist) · \(source.track.platform.title)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("应用资料与备选音源，保留所有条目") {
                        library.change { report.apply(&$0,merge:false) }; applied=true; self.report=nil
                    }
                    Button("确认合并同一录音",role:.destructive) { confirmMerge=true }.disabled(report.duplicates==0)
                }.disabled(job != nil || applied)
            }
        }.navigationTitle("刷新音乐库")
            .confirmationDialog("合并已检查的严格匹配歌曲？",isPresented:$confirmMerge,titleVisibility:.visible) {
                Button("合并",role:.destructive) {
                    if let report { library.change { report.apply(&$0,merge:true) }; applied=true; self.report=nil }
                }
                Button("取消",role:.cancel) {}
            } message: { Text("仅在各收藏、历史和自建歌单内部去重，保留原始顺序；不会删除音频文件或修改原平台歌单。建议先备份。") }
            .onDisappear { job?.cancel() }
    }
    private func start() {
        report=nil; applied=false
        job=Task {
            var draft=LibraryReview()
            defer { job=nil }
            var tracks=(library.data.favorites+library.data.recent+(library.data.localPlaylists ?? []).flatMap(\.tracks)).uniqueTracks()
            if includeRemote {
                for collection in library.data.playlists where !Task.isCancelled {
                    status="读取公开歌单：\(collection.name)"
                    var items:[Track]=[],page=1,more=true
                    while more,page<=100,!Task.isCancelled {
                        guard let result=try? await Catalog.detail(collection,page:page) else { break }
                        let count=items.count; items=(items+result.items).uniqueTracks()
                        more=result.more && items.count>count
                        page+=1
                    }
                    if !items.isEmpty {
                        await ResourceCache.shared.saveCollection(collection.key,tracks:items,page:max(1,page-1),more:more)
                        tracks=(tracks+items).uniqueTracks()
                    }
                }
            }
            let online=tracks.filter{$0.platform != .local}
            let scope=Array(online.prefix(1000))
            for track in scope {
                if Task.isCancelled { break }
                status="\(draft.checked)/\(scope.count) · \(track.title)"
                do {
                    let (updated,preferred,ok)=try await LibraryReviewService.inspect(track,settings:settings)
                    if updated != track { draft.replacements[track.key]=updated }
                    if let preferred { draft.preferred.append(preferred) }
                    if ok { draft.availableKeys.insert(track.key) } else { draft.unresolved+=1 }
                    draft.checked+=1
                } catch is CancellationError { break }
                catch { draft.checked+=1; draft.unresolved+=1 }
            }
            let lists=[library.data.favorites,library.data.recent]+(library.data.localPlaylists ?? []).map(\.tracks)
            for list in lists {
                let reviewed=list.filter{draft.availableKeys.contains($0.key)}
                var previous:[Track]=[]
                for item in reviewed {
                    let updated=draft.replacements[item.key] ?? item
                    if previous.contains(where:{TrackMatch.verified($0,updated)}) { draft.duplicates+=1 }
                    else { previous.append(updated) }
                }
            }
            report=draft
            status="\(Task.isCancelled ? "已停止，以下为已完成部分" : "检查完成")。\(online.count>1000 ? "本轮最多检查 1000 首在线曲目。" : "")"
        }
    }
}

struct LyricAppearanceScreen:View {
    @EnvironmentObject var settings:Settings
    @Environment(\.dismiss) private var dismiss
    @State private var size="30"
    @State private var played=""
    @State private var unplayed=""
    @State private var note=""
    var body:some View {
        NavigationStack {
            Form {
                Section("字号 · 1–200") {
                    Slider(value:Binding(get:{LyricAppearance.fontSize(Double(size) ?? 30)},set:{size=String(Int($0))}),in:1...200,step:1)
                    TextField("字号",text:$size).keyboardType(.numberPad)
                }
                Section("歌词颜色（RGB）") {
                    TextField("已播放 · 留空跟随主题",text:$played).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("未播放 · 留空跟随主题",text:$unplayed).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    VStack(alignment:.leading,spacing:8) {
                        Text("此刻的旋律").foregroundStyle(color(played,defaultColor:.primary))
                        Text("下一句歌词").foregroundStyle(color(unplayed,defaultColor:.secondary))
                    }.font(.system(size:CGFloat(min(60,LyricAppearance.fontSize(Double(size) ?? 30))),weight:.bold))
                    Text("输入 6 位十六进制 RGB，例如 FFCC00。留空自动跟随系统。").font(.caption).foregroundStyle(.secondary)
                }
                Button("恢复默认") {size="30";played="";unplayed="";note=""}
                if !note.isEmpty {Text(note).foregroundStyle(.red).font(.caption)}
            }.navigationTitle("歌词设置")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button("保存"){save()}}
                }
                .onAppear {size=String(Int(LyricAppearance.fontSize(settings.lyricFontSize)));played=settings.lyricPlayedRGB;unplayed=settings.lyricUnplayedRGB}
        }
    }
    private func color(_ raw:String,defaultColor:Color)->Color {
        guard let rgb=LyricAppearance.rgb(raw) else {return defaultColor}
        return Color(red:rgb.0,green:rgb.1,blue:rgb.2)
    }
    private func save() {
        let a=played.trimmingCharacters(in:.whitespacesAndNewlines),b=unplayed.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let n=Double(size),n.isFinite,(1...200).contains(n),
              (a.isEmpty || LyricAppearance.rgb(a) != nil),(b.isEmpty || LyricAppearance.rgb(b) != nil) else {note="请输入有效字号及 6 位 RGB。";return}
        settings.lyricFontSize=n;settings.lyricPlayedRGB=a;settings.lyricUnplayedRGB=b;dismiss()
    }
}
