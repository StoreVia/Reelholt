import AppKit
@main struct QueueSmoke {
    static func main() throws {
        prefs.register(defaults:["parallel":2,"threads":2,"hardware":false,"awake":false])
        let update = try JSONDecoder().decode(AppRelease.self,from:Data("""
        {"tag_name":"v1.10","draft":false,"prerelease":false,"assets":[{"name":"Reelholt-1.10-arm64.dmg","size":3000000}]}
        """.utf8))
        let newer = try update.isNewer(than:"1.9.3")
        let equal = try update.isNewer(than:"1.10.0")
        let older = try update.isNewer(than:"2.0")
        precondition(newer && !equal && !older)
        if Runtime.arch == "arm64" {
            precondition(update.installer?.url.absoluteString == "https://github.com/StoreVia/Reelholt/releases/download/v1.10/Reelholt-1.10-arm64.dmg")
        }
        let missing = AppRelease(tag_name:"v1.0.1",draft:false,prerelease:false,assets:[])
        let patch = try missing.isNewer(than:"1.0")
        precondition(patch && missing.installer == nil)
        for invalid in ["v1.2-beta","1..2","1.2/other","1"] {
            precondition((try? AppRelease.components(invalid)) == nil)
        }
        let beta = AppRelease(tag_name:"v1.1",draft:false,prerelease:true,assets:[])
        precondition((try? beta.isNewer(than:"1.0")) == nil)
        print("Stable release checks, numeric version ordering and installer matching passed")
        precondition(MediaSite.all.count == 12)
        for site in MediaSite.all {
            for host in site.hosts {
                precondition(MediaSite.match("https://www."+host+"/post")?.name == site.name)
            }
        }
        precondition(MediaSite.match("https://music.youtube.com/watch?v=demo")?.name=="YouTube")
        precondition(MediaSite.match("https://twitch.tv.example.com/clip")==nil)
        precondition(MediaSite.match("https://open.spotify.com/track/123")?.name=="Spotify")
        let event = try JSONDecoder().decode(Event.self,from:Data("""
        {"playlist":{"title":"Demo","site":"YouTube Music","note":"","tracks":[{"position":4,"title":"Song","artist":"Band","duration":190,"url":"https://music.youtube.com/watch?v=abcdefghijk"}]}}
        """.utf8))
        let playlist = event.playlist!
        precondition(playlist.recipe(index:0,recording:playlist.tracks[0],format:"Original",folder:"/tmp",smart:true)?["mode"] == "audio")
        let videos = Playlist(title:"Test",site:"YouTube",note:"",tracks:playlist.tracks,thumbnail:nil,url:nil)
        let native = videos.recipe(index:0,recording:videos.tracks[0],format:"Original",folder:"/tmp",smart:true)!
        precondition(native["mode"]=="both" && native["format"]=="original" && native["smart"]=="yes")
        let nativeAudio = videos.recipe(index:0,recording:videos.tracks[0],format:"Original audio",folder:"/tmp",smart:false)!
        precondition(nativeAudio["mode"]=="audio" && nativeAudio["format"]=="original")
        let audio = playlist.recipe(index:0,recording:playlist.tracks[0],format:"MP3",folder:"/tmp",smart:false)!
        precondition(audio["mode"]=="audio" && audio["number"]=="04" && audio["source"]==playlist.tracks[0].url)
        let video = playlist.recipe(index:0,recording:playlist.tracks[0],format:"MP4",folder:"/tmp",smart:true)!
        precondition(video["mode"]=="both" && video["smart"]=="yes")
        let spotify = Playlist(title:"Mix",site:"Spotify",note:"",tracks:playlist.tracks,thumbnail:nil,url:nil)
        for list in [spotify,playlist] {
            let song = list.tracks[0]
            let mp3 = list.recipe(index:0,recording:song,format:"MP3",folder:"/tmp",videoLimit:720,audioLimit:128,bitrate:256)!
            precondition(mp3["maxAudioKbps"]=="128" && mp3["audioKbps"]=="256" && mp3["maxHeight"]==nil)
            let original = list.recipe(index:0,recording:song,format:"Original",folder:"/tmp",audioLimit:96,bitrate:320)!
            precondition(original["format"]=="original" && original["audioKbps"]==nil && original["maxAudioKbps"]=="96")
        }
        let limited = videos.recipe(index:0,recording:videos.tracks[0],format:"Original",folder:"/tmp",videoLimit:720,audioLimit:96,bitrate:128)!
        precondition(limited["maxHeight"]=="720" && limited["audioKbps"]==nil && limited["maxAudioKbps"]==nil)
        let ordered = (1...38).map { Export(["playlistID":"mix","playlistTitle":"Mix","label":"Track "+String($0)]) }
        let list = WorkList()
        let single = Export(["label":"Previous"])
        single.didSave("/tmp/previous")
        list.jobs = [single] + ordered
        ordered[30].state = .running
        precondition(list.rows.first?.id == single.id.uuidString)
        let ids = list.rows.map(\.id)
        precondition(MediaRow.visible(list.rows,expanded:[],identity:{$0.id.uuidString}).count == 2)
        let open = MediaRow.visible(list.rows,expanded:["playlist-mix"],identity:{$0.id.uuidString})
        precondition(open.dropFirst(2).map(\.id) == ordered.map{$0.id.uuidString})
        ordered[30].didSave("/tmp/saved")
        ordered[31].state = .running
        precondition(ids == list.rows.map(\.id))
        print("Stable playlist order and 38 lazy track targets passed")
        print("Playlist quality settings passed")
        for src in [audio["source"]!, "https://youtu.be/abcdefghijk?t=1","https://youtube.com/shorts/abcdefghijk"] {
            precondition(Artwork.url(nil,source:src)?.absoluteString == "https://i.ytimg.com/vi/abcdefghijk/mqdefault.jpg")
        }
        precondition(Artwork.url("file:///tmp/test",source:"https://example.com/abcdefghijk") == nil)
        let preview = Export(video)
        let key = preview.key
        preview.recipe["artwork"] = "https://example.com/test.jpg"
        precondition(preview.key == key)
        print("Artwork URLs and duplicate detection passed")
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let source = root.appendingPathComponent("input.mp4").path
        let download = Export(["action":"download","source":"https://youtu.be/example"])
        download.state = .running
        download.progress = 0.03
        let row = JobProgress(job:download)
        precondition(row.job.displayedProgress == 0.03)
        var changes = 0
        let observation = row.job.objectWillChange.sink { changes += 1 }
        download.status = "Running Whisper locally…"
        download.worker = Engine()
        download.didSave("/tmp/result.srt")
        precondition(!download.active && download.status=="result.srt" && download.state == .saved)
        precondition(changes > 0 && row.job.displayedProgress == 1)
        download.progress = 0.03
        precondition(row.job.displayedProgress == 1)
        download.state = .failed
        precondition(row.job.displayedProgress == nil)
        observation.cancel()
        let jobs = WorkList()
        let app = Engine()
        jobs.owner = app
        func wait(_ condition:()->Bool) {
            let deadline = Date().addingTimeInterval(25)
            while !condition() && Date()<deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.04))
            }
            precondition(condition(),"Timed out")
        }
        let request = ["source":source,"folder":root.path,"action":"convert","mode":"both","format":"mp4","height":"0"]
        prefs.set(true,forKey:"recover")
        prefs.set(true,forKey:"duplicates")
        var second = request
        second["number"] = "02"
        var first = request
        first["number"] = "01"
        jobs.enqueue([first,second],playlistTitle:"Mix")
        jobs.enqueue([first,second],playlistTitle:"Mix")
        precondition(jobs.rows.count == 2 && jobs.rows.allSatisfy{$0.title == "Mix" && $0.items.count == 2 && $0.active})
        precondition(jobs.jobs[0].key == Export(first).key)
        precondition(jobs.rows[0].id != jobs.rows[1].id)
        let music = Engine()
        music.matchedURL = "https://music.youtube.com/watch?v=abcdef01234"
        let matchedSource = WorkspacePage(engine:music,page:.download,visible:true).source
        precondition(matchedSource==music.matchedURL)
        var link = request
        link["source"] = matchedSource
        link["action"] = "download"
        link["manifest"] = "temporary manifest"
        jobs.enqueue([link,link])
        precondition(jobs.jobs.count==5 && jobs.jobs.last?.recipe["source"]==music.matchedURL)
        let recovered = WorkList()
        precondition(recovered.jobs.count==5 && recovered.jobs.allSatisfy{$0.state == .recovered && $0.recipe["manifest"]==nil})
        precondition(recovered.rows.count == 3 && recovered.rows.last?.title == nil)
        jobs.control(jobs.jobs.last!,"cancel")
        jobs.jobs.removeLast()
        precondition(jobs.jobs.filter{$0.worker != nil}.count==2)
        jobs.control(jobs.jobs[0],"pause")
        jobs.control(jobs.jobs[1],"cancel")
        jobs.control(jobs.jobs[2],"pause")
        wait { jobs.jobs[3].state == .saved || jobs.jobs[3].state == .failed }
        precondition(jobs.jobs[0].state == .paused && jobs.jobs[1].state == .cancelled)
        jobs.control(jobs.jobs[0],"resume")
        jobs.control(jobs.jobs[2],"resume")
        jobs.control(jobs.jobs[1],"retry")
        wait { jobs.active.isEmpty && jobs.jobs.allSatisfy{$0.worker == nil} }
        for job in jobs.jobs { print(job.state,job.status) }
        precondition(jobs.jobs.allSatisfy{
            $0.state == .saved && $0.progress == 1 && $0.displayedProgress == 1 &&
            $0.status == URL(fileURLWithPath:$0.path).lastPathComponent && !$0.rendering
        })
        print("Stale 3% progress and completed file status checks passed")
        precondition(Set(jobs.jobs.map(\.path)).count==4)
        precondition(jobs.rows.count == 2 && jobs.rows.allSatisfy{!$0.active && $0.items.playlistProgress == 1 && $0.summary == "2 of 2 saved"})
        let reopened = WorkList()
        let paths = jobs.jobs.map(\.path).reversed()
        let history = reopened.historyRows(Array(paths) + ["/tmp/standalone"])
        precondition(history.count == 3 && history.last?.title == nil)
        precondition(history[0].items == Array(jobs.jobs.suffix(2)).map(\.path))
        precondition(history[1].items == Array(jobs.jobs.prefix(2)).map(\.path))
        reopened.clearHistory()
        precondition(WorkList().historyRows(Array(paths)).count == 4)
        print("Playlist grouping, recovery, completion, history order and clearing passed")
        jobs.enqueue([request,request])
        jobs.control(jobs.jobs.last!,"pause")
        var drained = false
        jobs.shutdown { drained = true }
        wait { drained }
        precondition(jobs.jobs.allSatisfy{$0.worker == nil})
        precondition(prefs.object(forKey:"interrupted")==nil)
        print("Recovery, duplicates, queue, pause, resume, retry, collision handling and shutdown passed")
    }
}
