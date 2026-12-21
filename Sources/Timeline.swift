import SwiftUI
import AVKit

struct Quality:Decodable,Identifiable {
    let id:String
    let label:String
    let containers:String?
}

struct Metadata:Decodable {
    let title,creator,thumbnail:String
    let sourceVideo,sourceAudio:String?
    let duration:Double
    let bytes:Int64?
    let audio,video:Bool
    let qualities,tracks:[Quality]
}

struct Timeline:Decodable {
    let duration:Double
    let frames:[String]
    let source:String
}

func timestamp(_ seconds:Double)->String {
    let ms = Int((max(0,seconds)*1000).rounded())
    let h = ms/3600000, m = ms/60000%60, s = ms/1000%60
    let clock = h>0 ? String(format:"%d:%02d:%02d",h,m,s) : String(format:"%d:%02d",m,s)
    return ms%1000==0 ? clock : clock+String(format:".%03d",ms%1000)
}

func parseTime(_ text:String)->Double? {
    let parts = text.split(separator:":",omittingEmptySubsequences:false)
    guard !parts.isEmpty,parts.count<=3 else { return nil }
    var time = 0.0
    for (i,p) in parts.enumerated() {
        guard let n = Double(p),n.isFinite,n>=0,(i==0 || n<60) else { return nil }
        time = 60*time+n
    }
    return time<1e8 ? time : nil
}

struct MediaCard:View {
    let info:Metadata
    let source:String
    let reload:()->Void
    var body:some View {
        HStack(spacing:15) {
            Cover(thumbnail:info.thumbnail,source:source,width:170,height:96,symbol:info.video ? "film" : "waveform")
            VStack(alignment:.leading,spacing:6) {
                Text(info.title).font(.system(size:16,weight:.semibold)).lineLimit(2)
                Text([info.creator,info.duration>0 ? timestamp(info.duration) : "",info.qualities.first.map{"Up to "+$0.label} ?? ""].filter{!$0.isEmpty}.joined(separator:"  ·  "))
                    .lineLimit(1).foregroundStyle(muted).font(.callout)
            }
            Spacer()
            Button(action:reload) { Image(systemName:"arrow.clockwise").foregroundStyle(purple).padding(8) }.help("Refresh available qualities")
        }.panel(14)
    }
}

struct Filmstrip:View {
    let visible:Bool
    let data:Timeline
    let exportProgress:Double?
    @Binding var start:String
    @Binding var end:String
    let ringtone:Bool
    @State private var pictures:[NSImage] = []
    @State private var player:AVPlayer?
    @State private var head = 0.0
    @State private var playing = false
    @State private var dragging:Int?
    @State private var canPlay = false
    let timer = Timer.publish(every:0.08,on:.main,in:.common).autoconnect()
    var length:Double { data.duration }
    var lower:Double { min(parseTime(start) ?? 0,length) }
    var upper:Double { min(max(lower,parseTime(end) ?? length),ringtone ? lower+30 : length,length) }
    var sound:Bool { data.frames.count==1 }

    var body:some View {
        VStack(spacing:10) {
            if !sound {
                ZStack {
                    Color.black
                    if !pictures.isEmpty {
                        Image(nsImage:pictures[min(pictures.count-1,Int(head/length*Double(pictures.count)))])
                            .resizable().scaledToFit()
                    }
                    if canPlay,let player {
                        PlayerSurface(player:player)
                    }
                }.frame(height:154).clipShape(RoundedRectangle(cornerRadius:10))
            }
            HStack(spacing:10) {
                if canPlay {
                    Button(action:play) {
                        Image(systemName:playing ? "pause.fill" : "play.fill")
                            .frame(width:30,height:30).foregroundStyle(.white).background(purple,in:Circle())
                    }.help("Play the selected range")
                }
                Text(timestamp(head)+" / "+timestamp(length)).monospacedDigit().font(.callout)
                Spacer()
                Text(timestamp(upper-lower)+" selected").monospacedDigit().foregroundStyle(purple).fontWeight(.semibold)
                Button("Reset") {
                    start = ""; end = ""; seek(0)
                }.foregroundStyle(muted)
            }
            HStack(spacing:0) {
                ForEach(0...4,id:\.self) { i in
                    if i>0 { Spacer() }
                    Text(timestamp((length*Double(i)/4*10).rounded()/10)).monospacedDigit()
                }
            }.font(.caption).foregroundStyle(muted).padding(.horizontal,9)
            GeometryReader { geo in
                let width = geo.size.width
                let left = width*lower/length
                let right = width*upper/length
                ZStack(alignment:.leading) {
                    HStack(spacing:0) {
                        ForEach(pictures.indices,id:\.self) { i in
                            Image(nsImage:pictures[i]).resizable()
                                .aspectRatio(sound ? width/62 : nil,contentMode:.fill)
                                .frame(width:width/CGFloat(pictures.count),height:62).clipped()
                        }
                    }.frame(width:width,height:62).background(Color.black)
                    Color.black.opacity(0.6).frame(width:left)
                    Color.black.opacity(0.6).frame(width:width-right).offset(x:right)
                    Rectangle().strokeBorder(purple,lineWidth:3).frame(width:max(0,right-left)).offset(x:left)
                    if let progress = exportProgress {
                        let done = (right-left)*progress
                        purple.opacity(0.4).frame(width:done).offset(x:left)
                        Rectangle().fill(.white).frame(width:3).offset(x:left+done-1)
                    } else {
                        Rectangle().fill(.white).frame(width:2).shadow(radius:2).offset(x:width*head/length-1)
                    }
                    handle.offset(x:left-9)
                    handle.offset(x:right-9)
                }.frame(width:width,height:62).contentShape(Rectangle())
                .overlay {
                    TrimSurface(lower:lower/length,upper:upper/length,change:{ choice,ratio in
                    dragging = choice
                    let time = ratio*length
                    let gap = min(0.05,length)
                    if choice==0 {
                        let t = max(0,min(time,(parseTime(end) ?? length)-gap))
                        start = timestamp(t)
                        seek(t)
                    } else if choice==1 {
                        let t = min(length,ringtone ? lower+30 : length,max(time,lower+gap))
                        end = timestamp(t)
                        seek(t)
                    } else { seek(time) }
                    },ended:{ dragging = nil }).padding(.horizontal,-12)
                }
            }.frame(height:62).padding(.horizontal,12)
            HStack {
                Button("Set start") { if head<upper { start = timestamp(head) } }.foregroundStyle(purple)
                Spacer()
                Text("Drag the purple handles or scrub to a frame").foregroundStyle(muted).font(.caption)
                Spacer()
                Button("Set end") { if head>lower { end = timestamp(ringtone ? min(head,lower+30) : head) } }.foregroundStyle(purple)
            }
        }
        .onAppear {
            pictures = data.frames.compactMap{ Data(base64Encoded:$0).flatMap { NSImage(data:$0) } }
            player = AVPlayer(url:URL(fileURLWithPath:data.source))
            seek(lower)
        }
        .onChange(of:visible) { _,on in if !on { player?.pause(); playing = false } }
        .onDisappear { player?.pause(); player = nil; playing = false; canPlay = false }
        .onChange(of:exportProgress != nil) { _,active in if active { seek(lower) } }
        .onChange(of:start) { _,_ in if dragging==nil { seek(lower) } }
        .onChange(of:end) { _,_ in if dragging==nil { seek(upper) } }
        .onReceive(timer) { _ in
            guard let player else { return }
            canPlay = player.currentItem?.status == .readyToPlay
            if playing {
                let t = player.currentTime().seconds
                if t.isFinite { head = max(0,min(t,length)) }
                if head>=upper || player.timeControlStatus == .paused { seek(min(head,upper)) }
            }
        }
    }
    var handle:some View {
        RoundedRectangle(cornerRadius:4).fill(purple).frame(width:18,height:62)
            .overlay(Capsule().fill(.white).frame(width:3,height:20))
    }
    func seek(_ t:Double) {
        player?.pause()
        player?.currentItem?.forwardPlaybackEndTime = .invalid
        playing = false
        head = min(length,max(0,t))
        player?.seek(to:CMTime(seconds:min(head,max(0,length-0.04)),preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
    }
    func play() {
        if playing { seek(head); return }
        if head<lower || head>=upper-0.05 { seek(lower) }
        player?.currentItem?.forwardPlaybackEndTime = CMTime(seconds:upper,preferredTimescale:600)
        playing = true
        player?.play()
    }
}

struct PlayerSurface:NSViewRepresentable {
    var player:AVPlayer
    func makeNSView(context:Context)->AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        return view
    }
    func updateNSView(_ view:AVPlayerView,context:Context) { view.player = player }
}

struct Song:Decodable {
    let position:Int?
    let title,artist:String
    let duration:Double
    let url:String?
    var query:String { [title,artist].filter{!$0.isEmpty}.joined(separator:" ") }
    var detail:String { [artist,duration>0 ? timestamp(duration) : ""].filter{!$0.isEmpty}.joined(separator:"  ·  ") }
}
struct SpotifyListing:Decodable {
    let title,kind,url,thumbnail:String
    let tracks:[Song]
}

struct SpotifyPicker:View {
    let listing:SpotifyListing
    @ObservedObject var engine:Engine
    let choose:(String)->Void
    @State private var query = ""
    @State private var index = 0
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:14) {
                Cover(thumbnail:listing.thumbnail,source:listing.url,width:74,height:74,symbol:"music.note")
                VStack(alignment:.leading,spacing:5) {
                    Text("Spotify · "+listing.kind.capitalized).foregroundStyle(muted).font(.callout)
                    Text(listing.title).font(.headline).lineLimit(2)
                    if listing.tracks.indices.contains(index) {
                        Text(listing.tracks[index].detail).foregroundStyle(muted).lineLimit(1)
                    }
                }
                Spacer()
                if let url = URL(string:listing.url) { Link("Open Spotify",destination:url).foregroundStyle(purple) }
            }
            if listing.kind != "track" {
                if listing.tracks.isEmpty {
                    Text("Spotify didn’t list tracks for this collection. Enter a song and artist below.").foregroundStyle(muted)
                } else {
                    Picker("Available tracks",selection:$index) {
                        ForEach(listing.tracks.indices,id:\.self) { i in
                            Text("\(i+1). "+listing.tracks[i].query).tag(i)
                        }
                    }.onChange(of:index) { _,i in query = listing.tracks[i].query }
                }
            }
            Divider()
            Text("Choose a YouTube Music recording for the audio. Spotify provides the listing and artwork.").font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            HStack {
                TextField("Song and artist",text:$query).textFieldStyle(.plain).field().onSubmit(search)
                Button("Find matches",action:search).foregroundStyle(.white).padding(.horizontal,16).frame(height:42).background(accent,in:RoundedRectangle(cornerRadius:9)).disabled(query.isEmpty)
            }
            ForEach(engine.matches.indices,id:\.self) { i in
                let song = engine.matches[i]
                if let value = song.url,let url = URL(string:value) {
                    HStack(spacing:14) {
                        Cover(source:value,width:62,height:40)
                        VStack(alignment:.leading,spacing:4) {
                            Text(song.title).lineLimit(2).fontWeight(.medium)
                            Text(song.detail).font(.callout).foregroundStyle(muted)
                        }
                        Spacer()
                        Link("Listen",destination:url).foregroundStyle(muted)
                        Button("Use this track") { choose(value) }.foregroundStyle(purple)
                    }
                }
            }
        }.panel()
        .onAppear { query = listing.tracks.first?.query ?? "" }
        .onChange(of:query) { _,_ in engine.matches = [] }
    }
    func search() {
        engine.matches = []
        engine.run(["action":"musicSearch","query":query])
    }
}

struct TrimSurface:NSViewRepresentable {
    let lower,upper:Double
    let change:(Int,Double)->Void
    let ended:()->Void
    final class Track:NSView {
        var lower = 0.0, upper = 1.0
        var change:((Int,Double)->Void)?
        var ended:(()->Void)?
        private var choice = 2
        private var offset = 0.0
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
        var span:CGFloat { max(1,bounds.width-24) }
        func x(_ ratio:Double)->CGFloat { 12+ratio*span }
        override func resetCursorRects() {
            let a = x(lower), b = x(upper)
            if b-a>32 { addCursorRect(NSRect(x:a+16,y:0,width:b-a-32,height:bounds.height),cursor:.crosshair) }
            for edge in [a,b] {
                addCursorRect(NSRect(x:edge-16,y:0,width:32,height:bounds.height).intersection(bounds),cursor:.resizeLeftRight)
            }
        }
        override func mouseDown(with event:NSEvent) {
            let point = convert(event.locationInWindow,from:nil).x
            let a = x(lower), b = x(upper)
            choice = min(abs(point-a),abs(point-b)) <= 16 ? (point < (a+b)/2 ? 0 : 1) : 2
            offset = choice == 2 ? 0 : point-(choice == 0 ? a:b)
            update(event)
        }
        private func update(_ event:NSEvent) {
            let point = convert(event.locationInWindow,from:nil).x
            change?(choice,min(1,max(0,(point-offset-12)/span)))
        }
        override func mouseDragged(with event:NSEvent) { update(event) }
        override func mouseUp(with event:NSEvent) { update(event); ended?() }
    }
    func makeNSView(context:Context)->Track { Track() }
    func updateNSView(_ view:Track,context:Context) {
        view.change = change
        view.ended = ended
        if view.lower != lower || view.upper != upper {
            view.lower = lower
            view.upper = upper
            view.window?.invalidateCursorRects(for:view)
        }
    }
}
