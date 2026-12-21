import SwiftUI

struct Playlist:Decodable {
    let title,site,note:String
    let tracks:[Song]
    let thumbnail,url:String?
    var spotify:Bool { site=="Spotify" }
    var music:Bool { site != "YouTube" }

    func videoOutput(_ format:String) -> Bool {
        format == "Original" ? !music : formats["Video"]!.contains(format)
    }

    func recipe(index:Int, recording:Song, format:String, folder:String, smart:Bool = false,
                videoLimit:Int = 0, audioLimit:Int = 0, bitrate:Int = 0) -> Recipe? {
        guard let source = recording.url,MediaSite.match(source)?.name=="YouTube" else { return nil }
        let number = String(format:"%0*d",max(2,String(tracks.last?.position ?? tracks.count).count),tracks[index].position ?? index+1)
        let video = videoOutput(format)
        var job:Recipe = ["action":"download","source":source,"label":number+" · "+(spotify ? "YouTube Music · " : "")+recording.title,
                "number":number,"mode":video ? "both":"audio","format":format == "Original audio" ? "original" : format.lowercased(),
                "folder":folder,"height":"0","smart":smart && video ? "yes":"no"]
        if video && videoLimit > 0 { job["maxHeight"] = String(videoLimit) }
        if !video && audioLimit > 0 { job["maxAudioKbps"] = String(audioLimit) }
        if ["MP3","M4A","Opus"].contains(format) && bitrate > 0 { job["audioKbps"] = String(bitrate) }
        return job
    }
}

struct PlaylistPicker:View {
    let list:Playlist
    @ObservedObject var engine:Engine
    @ObservedObject var queue:WorkList
    @Binding var folder:String
    @State private var selected:Set<Int>
    @State private var choice = [Int:Int]()
    @State private var format:String
    @State private var videoLimit = 0
    @State private var audioLimit = 0
    @State private var bitrate = 0
    @State private var makeFolder = true

    init(list:Playlist,engine:Engine,queue:WorkList,folder:Binding<String>) {
        self.list = list
        self.engine = engine
        self.queue = queue
        _folder = folder
        _selected = State(initialValue:Set(list.tracks.indices))
        _format = State(initialValue:"Original")
    }
    var ordered:[Int] { selected.sorted() }
    var unchecked:[Int] { list.spotify ? ordered.filter{engine.suggestions[$0]==nil} : [] }
    var missing:[Int] { list.spotify ? ordered.filter{engine.suggestions[$0]?.isEmpty==true} : [] }
    var destination:String {
        guard makeFolder else { return folder }
        let name = list.title.components(separatedBy:CharacterSet(charactersIn:"/:").union(.controlCharacters))
            .joined(separator:" ").trimmingCharacters(in:CharacterSet(charactersIn:". "))
        let safe = String(name.prefix(60))
        return URL(fileURLWithPath:folder).appendingPathComponent(safe.isEmpty ? "Playlist":safe).path
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Cover(thumbnail:list.thumbnail,source:list.tracks.first?.url ?? "",width:76,height:54,symbol:"music.note.list")
                VStack(alignment:.leading,spacing:4) {
                    Text(list.site).foregroundStyle(muted).font(.callout)
                    Text(list.title).font(.headline).lineLimit(2)
                }
                Spacer()
                if let value = list.url,let url = URL(string:value) { Link("Open Spotify",destination:url).foregroundStyle(purple) }
            }
            if !list.note.isEmpty { Text(list.note).foregroundStyle(muted).font(.callout) }
            if list.spotify {
                Text("Review the YouTube Music matches before downloading. Use the menu beside a track to choose a different recording.").font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            qualityControls
            HStack(spacing:14) {
                Text("\(selected.count) of \(list.tracks.count) selected").fontWeight(.medium)
                Spacer()
                Button("Select all") { selected = Set(list.tracks.indices) }.foregroundStyle(purple)
                Button("Clear") { selected = [] }.foregroundStyle(purple)
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(list.tracks.indices,id:\.self) { i in
                        row(i)
                        Divider()
                    }
                }
            }.frame(height:min(295,CGFloat(list.tracks.count)*(list.spotify ? 95:65)))
            if !missing.isEmpty {
                HStack {
                    Text("\(missing.count) unmatched · skipped when downloading").foregroundStyle(muted)
                    Spacer()
                    Button("Retry unmatched") { search(missing) }.foregroundStyle(purple)
                }
            }
            Toggle("Create a folder named after the playlist",isOn:$makeFolder)
            HStack {
                Image(systemName:"folder")
                Text(destination).lineLimit(1).truncationMode(.middle).help(destination)
                Spacer()
                Button("Change") { if let path = chooseDirectory() { folder = path } }.foregroundStyle(purple)
            }.font(.callout)
            let count = selected.count-missing.count
            Button {
                if !unchecked.isEmpty { search(unchecked) } else { enqueue() }
            } label:{
                Text(unchecked.isEmpty ? "Download \(count) selected" : "Find matches for \(unchecked.count) tracks")
                    .fontWeight(.semibold).frame(maxWidth:.infinity).frame(height:46)
                    .foregroundStyle(.white).background(accent,in:RoundedRectangle(cornerRadius:10))
            }.disabled(count==0).opacity(count==0 ? 0.45:1)
        }.panel()
    }

    private var qualityControls:some View {
        let video = list.videoOutput(format)
        let lossy = ["MP3","M4A","Opus"].contains(format)
        let options = list.music ? ["Original","MP3","M4A","FLAC","WAV","Opus"] : ["Original","Original audio","MP4","MKV","WebM","MP3","M4A","FLAC","WAV","Opus"]
        return VStack(alignment:.leading,spacing:8) {
            HStack(alignment:.top,spacing:14) {
                VStack(alignment:.leading) {
                    Text("Format")
                    Picker("Format",selection:$format) {
                        ForEach(options,id:\.self) { Text($0) }
                    }.labelsHidden()
                }
                VStack(alignment:.leading) {
                    Text(video ? "Video quality" : "Source audio")
                    if video {
                        Picker("Video quality",selection:$videoLimit) {
                            Text("Best available").tag(0)
                            ForEach([4320,2160,1440,1080,720,480,360,240,144],id:\.self) { h in
                                Text("Up to \(h)p").tag(h)
                            }
                        }.labelsHidden()
                    } else {
                        Picker("Source audio",selection:$audioLimit) {
                            Text("Best available").tag(0)
                            ForEach([256,192,160,128,96,64],id:\.self) { rate in
                                Text("Up to \(rate) kbps").tag(rate)
                            }
                        }.labelsHidden()
                    }
                }
                if lossy {
                    VStack(alignment:.leading) {
                        Text("Export bitrate")
                        Picker("Export bitrate",selection:$bitrate) {
                            Text("Automatic").tag(0)
                            ForEach([320,256,192,160,128,96,64],id:\.self) { rate in
                                Text("\(rate) kbps").tag(rate)
                            }
                        }.labelsHidden()
                    }
                }
            }.font(.callout).pickerStyle(.menu)
            Text((video ? videoLimit : audioLimit) > 0
                ? "Each item uses the best source within the limit, or the lowest available if all exceed it."
                : "Uses the best available source for each selected item.")
                .foregroundStyle(muted).font(.caption).fixedSize(horizontal:false,vertical:true)
            if lossy && bitrate > 0 {
                Text("Setting a bitrate re-encodes the audio. Higher bitrates can’t restore missing detail.")
                    .foregroundStyle(muted).font(.caption).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    func row(_ i:Int)->some View {
        let track = list.tracks[i]
        return HStack(spacing:10) {
            Toggle(track.title,isOn:Binding(get:{selected.contains(i)},set:{ value in
                if value { selected.insert(i) } else { selected.remove(i) }
            })).toggleStyle(.checkbox).labelsHidden()
            if let src = track.url, !list.spotify {
                Cover(source:src,width:64,height:38)
            } else if let options = engine.suggestions[i],let src = options.first?.url {
                Cover(source:options[choice[i] ?? 0].url ?? src,width:48,height:48)
            }
            Text(String(track.position ?? i+1)).foregroundStyle(muted).monospacedDigit()
            VStack(alignment:.leading,spacing:4) {
                Text(track.title).lineLimit(1).fontWeight(.medium)
                if !track.detail.isEmpty { Text(track.detail).lineLimit(1).foregroundStyle(muted).font(.callout) }
                if let options = engine.suggestions[i] {
                    if options.isEmpty {
                        Text("No match available").foregroundStyle(.orange).font(.callout)
                    } else {
                        let song = options[choice[i] ?? 0]
                        HStack {
                            Menu {
                                ForEach(options.indices,id:\.self) { n in
                                    Button(options[n].title+" · "+options[n].detail) { choice[i] = n }
                                }
                            } label:{ Text(song.title+" · "+song.detail).lineLimit(1) }
                            .menuStyle(.borderlessButton).foregroundStyle(purple)
                            if let value = song.url,let url = URL(string:value) { Link("Listen",destination:url).foregroundStyle(purple) }
                        }.font(.callout)
                    }
                }
            }
            Spacer()
        }.padding(.vertical,9).padding(.trailing,10)
    }
    func search(_ indices:[Int]) {
        let items:[[String:Any]] = indices.map { i in
            let song = list.tracks[i]
            return ["index":i,"title":song.title,"artist":song.artist,"duration":song.duration]
        }
        guard let data = try? JSONSerialization.data(withJSONObject:items) else { return }
        engine.run(["action":"playlistMatches","items":String(decoding:data,as:UTF8.self)])
    }
    func enqueue() {
        let path = destination
        let requests:[Recipe] = ordered.compactMap { i in
            let song:Song
            if list.spotify {
                guard let options = engine.suggestions[i],!options.isEmpty else { return nil }
                song = options[choice[i] ?? 0]
            } else { song = list.tracks[i] }
            return list.recipe(index:i,recording:song,format:format,folder:path,videoLimit:videoLimit,audioLimit:audioLimit,bitrate:bitrate)
        }
        engine.message = ""
        engine.failed = false
        queue.enqueue(requests,playlistTitle:list.title)
    }
}
