import Foundation
@main struct CoreTests {
    static var checks=0
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
        checks+=1
    }
    static func main() throws {
        let lines = Lyrics.parse("[ar:测试]\n[offset:100]\n[00:01.20][00:03.2]第一句\n[00:04.050]第二句",translation:"[00:01.30]Translation")
        require(lines.count == 3,"LRC multiple timestamps")
        require(abs(lines[0].time-1.3)<0.0001,"LRC offset/fraction")
        require(lines[0].translation == "Translation","translation")
        require(Lyrics.active(lines,at:0) == nil,"before first")
        require(Lyrics.active(lines,at:3.5) == 1,"active index")
        require(Lyrics.active(lines,at:99) == 2,"after last")
        let yrc = Lyrics.parse("[1000,1200](1000,500,0)你(1500,700,0)好")
        require(yrc.count == 1 && yrc[0].text == "你好" && yrc[0].words.count == 2,"YRC words")
        require(abs(yrc[0].words[1].end-2.2)<0.0001,"YRC word time")
        let merged = Lyrics.complete(yrc,base:Lyrics.parse("[00:01.00]你好\n[00:03.00]尾句"))
        require(merged.count == 2 && !merged[0].words.isEmpty,"complete word timeline with plain LRC")
        let enhanced = Lyrics.parse("[00:01.00]<00:01.00>Hey <00:01.50>you")
        require(enhanced[0].words.count == 2 && enhanced[0].text == "Hey you","enhanced LRC")
        require(Lyrics.parse("[ar:artist]\nempty\n[00:01.0]").isEmpty,"metadata ignored")
        require(PlayMode.order.next(current:2,count:3,automatic:true) == nil,"order end")
        require(PlayMode.repeatAll.next(current:2,count:3,automatic:true) == 0,"repeat wrap")
        require(PlayMode.repeatOne.next(current:1,count:3,automatic:true) == 1,"repeat one")
        require(PlayMode.repeatOne.next(current:1,count:3,automatic:false) == 2,"manual next")
        require(PlayMode.shuffle.next(current:0,count:1,automatic:false) == nil,"single shuffle")
        require(PlayMode.shuffle.next(current:0,count:2,automatic:true) == 1,"shuffle no immediate repeat")
        let a = Track(id:"1",title:"A",artist:"B",platform:.wy,playableUri:"https://example.com/private.mp3?token=123",extra:#"{"songmid":"1","cookie":"secret","albumName":"album"}"#)
        let b = Track(id:"1",title:"A",artist:"B",platform:.tx)
        require([a,a,b].uniqueTracks().count == 2,"cross-platform stable key")
        require(a.portable().playableUri.isEmpty && a.portable().metadata["cookie"] == nil,"portable privacy")
        require(a.portable().metadata["albumName"] == "album","portable metadata")
        var backup = LibraryBackup()
        backup.favorites = [a,a,b]
        let clean = try backup.validated()
        require(clean.favorites.count == 2 && clean.favorites[0].playableUri.isEmpty,"backup normalization")
        let encoded = try JSONEncoder().encode(clean)
        let roundtrip = try JSONDecoder().decode(LibraryBackup.self,from:encoded)
        require(roundtrip.favorites.count == 2,"backup roundtrip")
        let old = #"{"type":"nailong.music.library","version":1,"exportedAt":0,"favorites":[],"recent":[],"playlists":[],"searches":[]}"#
        let legacy = try JSONDecoder().decode(LibraryBackup.self,from:Data(old.utf8)).validated()
        require(legacy.version == 1 && legacy.statistics == nil,"Android v1")
        // Regression: the actual mutation used by Library.add must compile
        // and preserve uniqueness, platform identity and unrelated playlists.
        var edited = LibraryBackup()
        let c1 = MusicCollection(id:"local-test-a",name:"A",platform:.wy)
        let c2 = MusicCollection(id:"local-test-b",name:"B",platform:.wy)
        edited.localPlaylists = [.init(collection:c1,tracks:[]), .init(collection:c2,tracks:[b])]
        edited.addTrack(a,toPlaylist:c1.key)
        require(edited.localPlaylists?[0].tracks == [a],"add to local playlist")
        edited.addTrack(a,toPlaylist:c1.key)
        require(edited.localPlaylists?[0].tracks == [a],"deduplicate local playlist")
        edited.addTrack(b,toPlaylist:c1.key)
        require(edited.localPlaylists?[0].tracks == [a,b],"preserve distinct platform keys")
        require(edited.localPlaylists?[1].tracks == [b],"other playlist unchanged")
        let snapshot = edited.localPlaylists
        edited.addTrack(a,toPlaylist:"not-found")
        require(edited.localPlaylists == snapshot,"missing playlist no-op")
        edited.localPlaylists = nil
        edited.addTrack(a,toPlaylist:c1.key)
        require(edited.localPlaylists == nil,"missing playlist storage no-op")

        let meta=LXMetadata.parse("""
        /**
         * @name 示例源
         * @author Tester
         * @version 2.1
         * @description 本地测试
         */
        """,fallback:"fallback")
        require(meta.name=="示例源" && meta.author=="Tester" && meta.version=="2.1","LX metadata header")
        require(LXMetadata.parse("const x = 1",fallback:"filename").name=="filename","LX filename fallback")
        let support=try LXProtocol.capabilities(#"{"sources":{"wy":{"type":"music","actions":["musicUrl"],"qualitys":["320k","128k"]},"kg":{"type":"music","actions":["musicUrl"]},"tx":{"type":"music","actions":["lyric"],"qualitys":["128k"]}}}"#)
        require(support["wy"]==["320k","128k"],"LX standard init without status")
        require(support["kg"]==LXProtocol.qualities && support["tx"]==nil,"LX legacy quality default and action filter")
        require(LXProtocol.order("flac",supported:["flac24bit","320k","128k"])==["320k","128k"],"LX quality downgrade")
        require(LXProtocol.order("128k",supported:["flac","320k"]).isEmpty,"LX no quality upgrade")
        do { _=try LXProtocol.capabilities(#"{"status":false,"sources":{}}"#);fatalError("explicit LX init failure accepted") }
        catch MusicError.message { }
        do { _=try LXProtocol.capabilities(#"{"sources":{"wy":{"type":"music","actions":["musicUrl"],"qualitys":[]}}}"#);fatalError("empty capability accepted") }
        catch MusicError.message { }
        let index=LXProtocol.indexURLs("""
        # https://example.org/header.js
        [A](https://example.org/a.js?version=1)
        https://example.org/a.js?version=1
        https://example.org/b.js
        http://example.org/not.js
        https://127.0.0.1/local.js
        https://example.org/readme.md
        """)
        require(index==["https://example.org/a.js?version=1","https://example.org/b.js"],"cloud Markdown parser")
        require(LXProtocol.indexURLs("<html>https://example.org/a.js</html>").isEmpty,"cloud HTML rejection")
        for invalid in ["http://example.org/s.js","https://localhost/s.js","https://127.0.0.1/s.js","https://server.local/s.js","https://example.org:8443/s.js","https://user:pass@example.org/s.js"] {
            require((try? LXProtocol.httpsURL(invalid))==nil,"invalid script URL rejected")
        }
        require((try? LXProtocol.httpsURL("https://example.org/a.js")) != nil,"public HTTPS URL")
        let signed="http://media.example.org:8080/a.mp3?sig=a%2Bb%2F%3D&x=2"
        let media=try LXProtocol.mediaURL(signed)
        require(media.absoluteString==signed,"HTTP CDN scheme and signed query preserved")
        require((try? LXProtocol.httpsURL(signed))==nil,"script must remain HTTPS")
        for invalid in ["file:///tmp/a.mp3","http://127.0.0.1/a","http://localhost/a","https://192.168.1.1/a","http://server.local/a","http://user:pass@example.org/a","https://[::1]/a","https://example.org:99999/a","http://example.org/a b"] {
            require((try? LXProtocol.mediaURL(invalid))==nil,"unsafe media URL rejected: "+invalid)
        }
        let original=Track(id:"a",title:"同一首歌",artist:"甲 & 乙",platform:.wy,duration:180000)
        let matching=Track(id:"b",title:"同一首歌",artist:"乙、甲",platform:.tx,duration:182000)
        require(TrackMatch.verified(original,matching),"strict alternate track accepted")
        var different=matching;different.artist="丙"
        require(!TrackMatch.verified(original,different),"different artist rejected")
        different=matching;different.duration=0
        require(!TrackMatch.verified(original,different),"missing duration rejected")
        different=matching;different.extra=#"{"albumName":"Live"}"#
        require(!TrackMatch.verified(original,different),"different version rejected")
        let report=AnalyticsProtocol.payload(installation:"install",session:"session",visit:"visit",page:"home",elapsed:90000,closed:true,model:"iPhone",brand:"Apple",soc:"",vendor:"Apple",os:"27.0",sdk:27,app:"1.0")
        let wire=try JSONSerialization.jsonObject(with:JSONEncoder().encode(report)) as! [String:Any]
        require(Set(wire.keys)==Set(["installation","session","visit","page","elapsed","closed","model","brand","soc","soc_vendor","os","sdk","app"]),"Android analytics wire keys")
        require(wire["elapsed"] as? Int==86400 && wire["closed"] as? Bool==true && wire["app"] as? String=="1.0" && wire["sdk"] as? Int==27,"analytics wire types and elapsed bound")
        require(AnalyticsProtocol.page("private-song-title")=="detail" && AnalyticsProtocol.heartbeatSeconds==30 && AnalyticsProtocol.queueCapacity==32,"analytics page privacy and cadence")

        let kg=Track(id:"id",title:"title",artist:"artist",platform:.kg,playableUri:"https://example.org/secret",duration:123000,extra:#"{"hash":"hash128","_types":{"320k":{"hash":"hash320","size":"123","cookie":"private"}},"types":[{"type":"320k","hash":"hash320"}],"cookie":"private"}"#)
        let info=LXProtocol.musicInfo(kg)
        require(info["songmid"] as? String=="id" && info["songId"] as? String=="id","LX ID defaults")
        require(info["interval"] as? String=="02:03" && info["_interval"] as? Int64==123,"LX duration")
        let quality=info["_types"] as? [String:[String:Any]]
        require(quality?["320k"]?["hash"] as? String=="hash320","LX per-quality hash")
        require(info["cookie"]==nil && info["playableUri"]==nil && quality?["320k"]?["cookie"]==nil,"LX credential filtering")

        backup.version = 99
        do { _ = try backup.validated(); fatalError("unknown version accepted") }
        catch MusicError.message { }
        require(clockText(123.1) == "2:03" && clockText(.nan) == "0:00","time format")
        let qq = PlaylistLinkPolicy.parse("分享 https://y.qq.com/n/ryqq/playlist/12345678901",fallback:.wy)
        require(qq?.platform == .tx && qq?.id == "12345678901","QQ long playlist ID")
        require(PlaylistLinkPolicy.parse("https://music.163.com/#/playlist?id=7654321",fallback:.tx)?.id=="7654321","NetEase SPA fragment")
        require(PlaylistLinkPolicy.parse("https://www.kuwo.cn/playlist_detail/123",fallback:.wy)?.platform == .kw,"Kuwo route")
        require(PlaylistLinkPolicy.parse("https://y.qq.com.evil.example/playlist/42",fallback:.tx)==nil,"spoofed domain rejected")
        require(PlaylistLinkPolicy.parse("https://y.qq.com/song?id=42",fallback:.tx)==nil,"song URL not playlist")
        require(PlaylistLinkPolicy.parse("https://y.qq.com/redirect?url=https://music.163.com/playlist?id=42",fallback:.tx)==nil,"nested URL rejected")
        require(PlaylistLinkPolicy.trusted("http://url.cn/example")?.scheme=="https","short share upgrades HTTPS")
        require(PlaylistLinkPolicy.trusted("https://user@y.qq.com/playlist/12")==nil,"URL credentials rejected")
        require(DownloadQuality.candidates("master",allowLower:true)==["master","atmos_plus","atmos","flac24bit","flac","320k","128k"],"seven-tier downgrade")
        require(DownloadQuality.candidates("flac",allowLower:true)==["flac","320k","128k"],"downgrade from selected quality")
        require(DownloadQuality.candidates("master",allowLower:false)==["master"],"downgrade disabled")
        let extended=try LXProtocol.capabilities(#"{"sources":{"wy":{"type":"music","actions":["musicUrl"],"qualitys":["master","flac","128k","unknown"]}}}"#)
        require(extended["wy"]==["master","flac","128k"],"explicit extended LX quality support")
        require(LyricAppearance.fontSize(0)==1 && LyricAppearance.fontSize(300)==200 && LyricAppearance.fontSize(.nan)==30,"lyric font bounds")
        let rgb=LyricAppearance.rgb("#FF8000")
        require(rgb?.0==1 && abs((rgb?.1 ?? 0)-128.0/255)<0.00001 && rgb?.2==0,"RGB color parsing")
        require(LyricAppearance.rgb("ZZZZZZ")==nil,"invalid RGB")
        let syllable=LyricWord(start:1,end:3,text:"你好")
        require(LyricSweep.fraction(syllable,at:2)==0.5,"lyric media-time progress")
        let clusters=LyricSweep.clusters(syllable,at:1.5)
        require(clusters.count==2 && clusters[0].1==0.5 && clusters[1].1==0,"continuous grapheme highlight")
        let krc=Lyrics.parse("[1000,1000]<0,500,0>你<500,500,0>好")
        require(krc.first?.text=="你好" && krc.first?.words.last?.start==1.5,"decoded KRC relative timing")
        let qrc=Lyrics.parse("[1000,1000]你(1000,500)好(1500,500)")
        require(qrc.first?.text=="你好" && qrc.first?.words.last?.start==1.5,"decoded QRC absolute timing")
        var mergeBackup=LibraryBackup()
        mergeBackup.favorites=[original,matching]
        var review=LibraryReview()
        review.apply(&mergeBackup,merge:true)
        require(mergeBackup.favorites.count==2,"unverified availability prevents merge")
        review.availableKeys=[original.key,matching.key]
        review.apply(&mergeBackup,merge:false)
        require(mergeBackup.favorites.count==2,"keep-all option retains alternatives")
        review.apply(&mergeBackup,merge:true)
        require(mergeBackup.favorites.count==1,"explicit verified dedup")
        print("PASS: \(checks) assertions (library, lyrics, LX, verified alternatives and analytics)")
    }
}
