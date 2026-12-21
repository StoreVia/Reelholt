import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import AVFoundation

let purple = adaptive(NSColor(red:0.39,green:0.28,blue:0.91,alpha:1),NSColor(red:0.72,green:0.64,blue:1,alpha:1))
let ink = Color(nsColor:.labelColor)
let muted = Color(nsColor:.secondaryLabelColor)
let line = Color(nsColor:.separatorColor)
let lilac = adaptive(NSColor(red:0.93,green:0.92,blue:1,alpha:1),NSColor(red:0.23,green:0.19,blue:0.36,alpha:1))
let bg = adaptive(NSColor(red:0.973,green:0.976,blue:0.99,alpha:1),NSColor(white:0.095,alpha:1))
let formats = ["Image":["PNG","JPG","HEIC","WebP","TIFF","BMP","GIF","PDF"],
               "Video":["MP4","MOV","MKV","WebM","AVI","GIF"],
               "Audio":["MP3","M4A","M4R","WAV","FLAC","AAC","AIFF","OGG","Opus"]]
let heights = ["Best available","2160p","1080p","720p","480p","240p","144p"]
let modes = ["Video + audio","Audio only","Video only"]
enum Page: String, CaseIterable {
    case download = "Downloader", convert = "Converter", compress = "Compressor", edit = "Editor", ringtone = "Ringtone", tools = "Media tools", images = "Image tools", ai = "AI Studio", queue = "Queue", history = "History", modules = "Modules", preferences = "Settings"
    var icon:String {
        switch self {
        case .download:return "arrow.down.to.line"
        case .convert:return "arrow.triangle.2.circlepath"
        case .compress:return "arrow.down.right.and.arrow.up.left"
        case .edit:return "slider.horizontal.3"
        case .ringtone:return "bell.badge"
        case .tools:return "scissors"
        case .images:return "photo.on.rectangle"
        case .ai:return "sparkles"
        case .queue:return "list.bullet.rectangle"
        case .preferences:return "gearshape"
        case .history:return "clock.arrow.circlepath"
        case .modules:return "shippingbox"
        }
    }
}

@main struct Reelholt: App {
    @AppStorage("theme") var theme = "System"
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("Reelholt",id:"reelholt") {
            Content(engine:delegate.engine).preferredColorScheme(theme=="System" ? nil : theme=="Light" ? .light : .dark).onAppear {
                WorkList.shared.owner = delegate.engine
                RuntimeSetup.shared.begin()
                if !Shortcuts.shared.register(prefs.bool(forKey:"hotkeys")) { prefs.set(false,forKey:"hotkeys") }
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps:true)
            }
        }.windowStyle(.hiddenTitleBar).defaultSize(width:1020,height:755)
    }
}

struct Event:Decodable {
    var progress,duration:Double?
    var done,failed,rendering,audio,video:Bool?
    var manifest,details:String?
    var height:Int?
    var step:Int?
    var log:String?
    var status:String?
    var path:String?
    var error:String?
    var playlist:Playlist?
    var matchIndex:Int?
    var spotify:SpotifyListing?
    var matches:[Song]?
    var metadata:Metadata?
    var timeline:Timeline?
}

final class Engine: ObservableObject {
    @Published var playlist:Playlist?
    @Published var suggestions = [Int:[Song]]()
    @Published var listingBusy = false
    private var stoppedListing = false
    func stopListing() {
        stoppedListing = true
        control("cancel")
    }
    @Published var spotify:SpotifyListing?
    @Published var matches:[Song] = []
    @Published var matchedURL:String?
    @Published var metadata:Metadata?
    @Published var timeline:Timeline?
    @Published var busy = false
    @Published var message = ""
    @Published var failed = false
    @Published var result = ""
    @Published var history = UserDefaults.standard.stringArray(forKey:"history") ?? [] {
        didSet { UserDefaults.standard.set(history,forKey:"history") }
    }
    @Published var progress:Double?
    @Published var rendering = false
    @Published var details = ""
    @Published var sourceHeight = 0
    @Published var seconds = 0.0
    @Published var video:Bool?
    @Published var audio:Bool?
    @Published var step = 0
    var observer:((Event)->Void)?
    var manifest:String?
    func control(_ command:String) { send(["action":command]) }
    private var process:Process?
    private var writer:FileHandle?
    private let sends = DispatchQueue(label:"Reelholt.requests")
    private var completion:(()->Void)?

    func clear() {
        playlist = nil
        suggestions = [:]
        spotify = nil
        matches = []
        matchedURL = nil
        manifest = nil
        timeline = nil
        metadata = nil
        details = ""
        seconds = 0
        sourceHeight = 0
        video = nil
        audio = nil
        discardPreview()
    }
    func discardPreview() {
        if !busy && writer != nil { send(["action":"clear"]) }
    }

    func shutdown(_ finish:@escaping ()->Void) {
        completion = finish
        timeline = nil
        manifest = nil
        if let writer {
            sends.async { try? writer.close() }
        } else { finished() }
    }

    private func reply(after seconds:Double) {
        let timer = Timer(timeInterval:seconds,repeats:false) { _ in self.completion?() }
        RunLoop.main.add(timer,forMode:.common)
        RunLoop.main.add(timer,forMode:.modalPanel)
    }

    private func finished() {
        step = 3
        if observer != nil { completion?() } else { reply(after:0.45) }
    }

    func run(_ request:[String:String]) {
        guard !busy, completion == nil else { return }
        busy = true
        listingBusy = request["action"]=="playlistMatches" || request["action"]=="metadata"
        stoppedListing = false
        failed = false
        result = ""
        progress = nil
        rendering = false
        message = request["action"]=="probe" ? "Reading media information…" : "Starting…"
        if process == nil {
            do { try launch() }
            catch {
                busy = false
                failed = true
                message = error.localizedDescription
                return
            }
        }
        var job = request
        if request["remote"]=="yes" { job["manifest"] = manifest }
        send(job)
    }

    private func send(_ request:[String:String]) {
        guard let writer else { return }
        sends.async {
            do {
                var data = try JSONSerialization.data(withJSONObject:request)
                data.append(10)
                try writer.write(contentsOf:data)
            } catch { try? writer.close() }
        }
    }

    private func receive(_ event:Event) {
        if let index = event.step { step = index; return }
        defer { observer?(event) }
        if let status = event.status {
            message = status
            progress = nil
            rendering = event.rendering ?? false
        }
        if let value = event.progress { progress = min(1,max(0,value)) }
        if let listing = event.spotify { spotify = listing }
        if let list = event.playlist { playlist = list }
        if let songs = event.matches {
            if let index = event.matchIndex { suggestions[index] = songs }
            else { matches = songs }
        }
        if let info = event.metadata { metadata = info; manifest = event.manifest; seconds = info.duration }
        if let height = event.height { sourceHeight = height }
        if let value = event.duration { seconds = value }
        if let value = event.details { details = value; audio = event.audio; video = event.video }
        if let data = event.timeline { timeline = data }
        if let file = event.path {
            result = file

            message = "Saved "+URL(fileURLWithPath:file).lastPathComponent
        }
        if let error = event.error { failed = true; message = error }
        if event.done == true {
            listingBusy = false
            if stoppedListing { message = ""; failed = false }
            else if event.failed == true && !failed { failed = true; message = "Processing failed. Check Modules." }
            busy = false
            rendering = false
        }
    }

    private func launch() throws {
        let task = Process(), input = Pipe(), output = Pipe()
        var env = Runtime.environment()
        env["FLUX_UPSCALER"] = prefs.string(forKey:"upscaler")
        task.environment = env
        task.executableURL = Runtime.root.appendingPathComponent("python/bin/python3")
        task.arguments = ["-I","-B",Bundle.main.resourceURL!.appendingPathComponent("supervisor.py").path]
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        process = task
        writer = input.fileHandleForWriting
        _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        DispatchQueue.global(qos:.userInitiated).async {
            var buffer = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of:10) {
                    if let event = try? JSONDecoder().decode(Event.self,from:buffer[..<end]) {
                        RunLoop.main.perform(inModes:[.default,.modalPanel,.eventTracking]) { self.receive(event) }
                    }
                    buffer.removeSubrange(...end)
                }
            }
            task.waitUntilExit()
            RunLoop.main.perform(inModes:[.default,.modalPanel,.eventTracking]) {
                self.process = nil
                self.writer = nil
                self.busy = false
                if self.completion != nil {
                    if task.terminationStatus == 0 && self.step == 3 { self.finished() }
                    else {
                        self.failed = true
                        self.message = "Cleanup interrupted. Reelholt will retry cache cleanup on launch."
                        self.reply(after:2)
                    }
                } else {
                    self.failed = true
                    self.message = "Media service stopped. Please retry."
                    self.timeline = nil
                    self.observer?(Event(done:true,failed:true))
                }
            }
        }
    }
}

final class AppDelegate:NSObject, NSApplicationDelegate {
    let engine = WorkspaceEngines.all[.history]!
    override init() {
        prefs.register(defaults:["parallel":2,"threads":4,"hardware":true,"awake":true,"duplicates":true])
        super.init()
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.servicesProvider = self
    }
    func application(_ application:NSApplication,open urls:[URL]) {
        receiveFiles(urls)
    }
    @objc func sendToReelholt(_ pasteboard:NSPasteboard,userData:String?,error:AutoreleasingUnsafeMutablePointer<NSString?>) {
        if let urls = pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] {
            receiveFiles(urls)
            NSApp.activate(ignoringOtherApps:true)
        }
    }
    private func receiveFiles(_ urls:[URL]) {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let files = urls.filter { $0.isFileURL && $0.resolvingSymlinksInPath().standardizedFileURL.path != bundle }
        if !files.isEmpty { WorkList.shared.incoming += files }
    }
    private var panel:NSPanel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if panel != nil { return .terminateLater }
        let confirmation = NSAlert()
        confirmation.messageText = "Quit Reelholt?"
        let active = WorkList.shared.active.count
        confirmation.informativeText = (active > 0 ? "\(active) unfinished job(s) will stop. " : "") +
            "Unsaved edits and temporary files will be discarded. Saved files and installed tools will stay on your Mac."
        confirmation.addButton(withTitle:"Cancel").keyEquivalent = "\u{1b}"
        confirmation.addButton(withTitle:"Quit").hasDestructiveAction = true
        guard confirmation.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        let window = NSPanel(contentRect:NSRect(x:0,y:0,width:380,height:220),
                             styleMask:[.titled],backing:.buffered,defer:false)
        panel = window
        window.title = "Closing Reelholt"
        window.contentView = NSHostingView(rootView:Closing(engine:engine))
        window.level = .modalPanel
        window.hidesOnDeactivate = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        engine.step = 1
        RuntimeSetup.shared.shutdown {
            WorkList.shared.shutdown {
                WorkspaceEngines.shutdown {
                    self.engine.shutdown { sender.reply(toApplicationShouldTerminate:true) }
                }
            }
        }
        return .terminateLater
    }
}

struct Closing:View {
    @ObservedObject var engine:Engine
    let items = ["Check background processes","Stop Reelholt media tools","Remove temporary files"]
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(engine.step==3 ? "Ready to close" : "Closing Reelholt…").font(.title2.bold())
            ForEach(items.indices,id:\.self) { index in
                HStack {
                    if index == engine.step { ProgressView().controlSize(.small).frame(width:18) }
                    else { Image(systemName:index < engine.step ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index < engine.step ? purple : muted).frame(width:18) }
                    Text(items[index])
                }
            }
            ProgressView(value:Double(engine.step),total:3).tint(purple)
            if engine.failed && engine.message.hasPrefix("Cleanup") { Text(engine.message).foregroundStyle(.red) }
        }.padding(24).frame(width:380)
    }
}

extension View {
    func panel(_ space:CGFloat = 22) -> some View {
        padding(space).background(paper,in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).stroke(line,lineWidth:1))
            .shadow(color:ink.opacity(0.025),radius:5,y:3)
    }
    func field() -> some View {
        padding(.horizontal,13).frame(height:42)
            .background(paper,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(line))
    }
}

struct MediaSite:Decodable {
    let name:String
    let hosts:[String]
    let hint:String
    static let all:[MediaSite] = {
        guard let url = Bundle.main.url(forResource:"platforms",withExtension:"json"),
              let data = try? Data(contentsOf:url),
              let sites = try? JSONDecoder().decode([MediaSite].self,from:data) else { return [] }
        return sites
    }()
    static func match(_ text:String)->MediaSite? {
        guard let url = URL(string:text.trimmingCharacters(in:.whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),["http","https"].contains(scheme),
              url.user == nil,let host = url.host?.lowercased() else { return nil }
        return all.first { site in site.hosts.contains { host==$0 || host.hasSuffix("."+$0) } }
    }
}

struct Hero:View {
    @Binding var link:String
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var showingSites = false
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Media downloader").font(.system(size:27,weight:.semibold)).tracking(-0.7)
                Spacer()
                Button { showingSites.toggle() } label:{
                    Label("Supported sites",systemImage:"info.circle").foregroundStyle(purple)
                }.popover(isPresented:$showingSites) {
                    VStack(alignment:.leading,spacing:11) {
                        Text("Supported sites").font(.headline)
                        Divider()
                        ForEach(MediaSite.all,id:\.name) { site in
                            HStack {
                                PlatformMark(name:site.name,size:21)
                                Text(site.name).fontWeight(.medium)
                                Spacer()
                                Text(site.hint).foregroundStyle(muted)
                            }
                        }
                        Divider()
                        Text("Paste public posts, tracks or playlists from YouTube, YouTube Music or Spotify. Spotify tracks use YouTube Music matches.").font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    }.padding(20).frame(width:380)
                }
            }
            HStack(spacing:12) {
                if let site = MediaSite.match(link) {
                    PlatformMark(name:link.lowercased().contains("music.youtube.com/") ? "YouTube Music" : site.name,size:29)
                        .transition(reduced ? .identity : .scale.combined(with:.opacity))
                } else { Image(systemName:"link").foregroundStyle(muted).font(.system(size:17)) }
                TextField("Paste a video, track or playlist link",text:$link).textFieldStyle(.plain).font(.system(size:15))
                if !link.isEmpty {
                    Button { link = "" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(muted) }
                }
                Button { link = NSPasteboard.general.string(forType:.string) ?? link } label:{
                    Label("Paste",systemImage:"doc.on.clipboard").fontWeight(.medium).foregroundStyle(purple)
                        .padding(.horizontal,14).frame(height:34).background(lilac,in:RoundedRectangle(cornerRadius:8))
                }
            }.padding(.leading,16).padding(.trailing,10).frame(height:54)
                .background(bg,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(line))
            if let site = MediaSite.match(link) {
                HStack(spacing:8) {
                    Label(site.name,systemImage:"checkmark.circle.fill").fontWeight(.medium).foregroundStyle(purple)
                    Text(site.hint).foregroundStyle(muted)
                }
            } else if link.isEmpty {
                PlatformStrip()
            } else {
                Text("Check the link or choose Supported sites to see available platforms.").foregroundStyle(muted).font(.callout)
            }
        }.panel(24).animation(reduced ? nil : .snappy(duration:0.28),value:MediaSite.match(link)?.name)
    }
}

struct Content:View {
    @Namespace private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduced
    var motion:Animation? { reduced ? nil : .snappy(duration:0.32) }
    @ObservedObject var setup = RuntimeSetup.shared
    @ObservedObject var engine:Engine
    @ObservedObject var queue = WorkList.shared
    @State var page = Page.download
    @State private var visited:Set<Page> = [.download]
    @State private var hovered:Page?
    func navigate(_ item:Page) {
        guard page != item else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        visited.insert(item)
        withAnimation(motion) { page = item }
    }
    var body:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            ZStack {
                ForEach(Page.allCases.filter { visited.contains($0) },id:\.self) { screen in
                    WorkspacePage(engine:screen == .history ? engine : WorkspaceEngines.all[screen]!,
                                  page:screen, visible:page == screen)
                        .opacity(page == screen ? 1 : 0)
                        .allowsHitTesting(page == screen)
                        .accessibilityHidden(page != screen)
                        .disabled(page != screen)
                        .zIndex(page == screen ? 1 : 0)
                }
            }.background(bg)
                .overlay(alignment:.topTrailing) {
                    ActivityStack(queue:queue,page:page,navigate:navigate)
                }
        }.frame(minWidth:925,minHeight:675).foregroundStyle(ink).tint(purple)
            .font(.system(size:14)).buttonStyle(.plain)
            .sheet(isPresented:$setup.presented) { SetupSheet(setup:setup) }
            .background(WindowCloseGuard())
            .onReceive(Timer.publish(every:0.25,on:.main,in:.common).autoconnect()) { _ in
                guard setup.ready,!setup.presented else { return }
                if let target = queue.jump { queue.jump = nil; navigate(target) }
                if !queue.incoming.isEmpty { navigate(.convert) }
            }
    }
    var sidebar:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6) {
                Image(nsImage:NSApp.applicationIconImage).resizable().scaledToFit().frame(width:48,height:48)
                Text("Reelholt").font(.system(size:23,weight:.semibold)).tracking(-0.7)
            }.padding(.leading,6).padding(.bottom,10)
            Text("WORKSPACE").font(.system(size:10,weight:.bold)).tracking(1.25).foregroundStyle(muted).padding(.leading,14).padding(.bottom,5)
            ForEach(Page.allCases,id:\.self) { item in
                if item == .modules { Spacer() }
                Button {
                    navigate(item)
                } label:{
                    HStack(spacing:11) {
                        Image(systemName:item.icon).symbolEffect(.bounce,value:!reduced && page==item).frame(width:20).font(.system(size:16,weight:.medium))
                        Text(item == .queue && !queue.active.isEmpty ? "Queue  ·  \(queue.active.count)" : item.rawValue).font(.system(size:13.5,weight:page==item ? .semibold : .medium))
                    }.padding(.leading,13).frame(maxWidth:.infinity,alignment:.leading).frame(height:36)
                        .foregroundStyle(page==item ? purple : hovered==item ? ink : muted)
                        .background {
                            if hovered == item {
                                RoundedRectangle(cornerRadius:10).fill(ink.opacity(0.085))
                            }
                            if page == item {
                                RoundedRectangle(cornerRadius:10).fill(lilac).matchedGeometryEffect(id:"selection",in:navigation)
                            }
                        }
                        .contentShape(Rectangle())
                }.onHover { inside in
                    withAnimation(motion) {
                        if inside { hovered = item } else if hovered == item { hovered = nil }
                    }
                }
            }
        }.padding(.horizontal,14).padding(.top,47).padding(.bottom,21).frame(width:205).background(paper).ignoresSafeArea()
    }

}

struct WorkspacePage:View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var motion:Animation? { reduced ? nil : .snappy(duration:0.32) }
    @ObservedObject var setup = RuntimeSetup.shared
    @ObservedObject var engine:Engine
    @ObservedObject var queue = WorkList.shared
    let page:Page
    let visible:Bool
    @State var files = [URL]()
    @State var options = EditOptions()
    @State var cropRect = CropCanvas.full
    @FocusState var historyFocused:Bool
    @State var selectedHistory:String?
    @State private var expandedHistory = Set<String>()
    @State var suggested = ""
    @State var pasteCount = -1
    @AppStorage("clipboard") var clipboard = false
    @State var quickURL:URL?
    @State var selectedTrack = ""
    @AppStorage("upscaler") var upscaler = ""
    @State var link = ""
    @State var file:URL?
    @State var kind = "Video"
    @State var mode = 0
    @State var format = "Original"
    @State var quality = heights[0]
    @State var trim = false
    @State var start = ""
    @State var end = ""
    var duration:String {
        (engine.seconds>0 ? "  ·  "+timestamp(engine.seconds) : "")+(engine.details.isEmpty ? "" : "  ·  "+engine.details)
    }
    @State var hovering = false
    @AppStorage("folder") var defaultFolder = NSHomeDirectory()+"/Downloads"
    @State var folder = prefs.string(forKey:"folder") ?? NSHomeDirectory()+"/Downloads"
    var image:Bool { kind=="Image" }
    var outputKind:String { image ? "Image" : mode==1 ? "Audio" : "Video" }
    var buttonName:String { page == .download ? (engine.matchedURL == nil ? "Download" : "Download from YouTube Music") : files.count>1 ? "Queue \(files.count) files" : "Export "+format }
    @ViewBuilder var body:some View {
        if page == .queue {
            QueueView(queue:queue,visible:visible)
        } else if page == .history {
            history.quickLookPreview($quickURL)
        } else {
            toolPage
        }
    }
    var toolPage:some View {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    switch page {
                    case .preferences: Preferences(queue:queue)
                    case .queue,.history: EmptyView()
                    case .tools,.ai,.images: Studio(queue:queue,page:page,folder:$folder).id(page)
                    case .modules: modules
                    default:
                        Group {
                            if page == .download {
                                if clipboard && !suggested.isEmpty && suggested != link {
                                    Button { link = suggested; suggested = "" } label:{
                                        Label("Use copied link  ·  "+suggested,systemImage:"doc.on.clipboard").lineLimit(1).foregroundStyle(purple)
                                    }
                                }
                                if link.isEmpty && !engine.busy {
                                    DownloadIllustration().transition(reduced ? .identity : .opacity.combined(with:.scale(scale:0.87)))
                                }
                                Hero(link:$link).onSubmit { fetchInfo() }.onChange(of:link) { _,_ in
                                    reset("Video")
                                    engine.message = ""
                                }
                                if let list = engine.playlist {
                                    PlaylistPicker(list:list,engine:engine,queue:queue,folder:$folder)
                                } else if let info = engine.metadata {
                                    if engine.matchedURL != nil {
                                        HStack {
                                            Label("Audio from YouTube Music",systemImage:"music.note")
                                            Spacer()
                                            Button("Change match") { changeMatch() }.foregroundStyle(purple)
                                        }
                                    }
                                    MediaCard(info:info,source:source,reload:fetchInfo).transition(reduced ? .identity : .opacity.combined(with:.offset(y:12)))
                                } else if let listing = engine.spotify {
                                    SpotifyPicker(listing:listing,engine:engine) { chosen in
                                        engine.matchedURL = chosen
                                        kind = "Audio"; mode = 1; format = "Original"
                                        engine.run(["action":"metadata","source":chosen])
                                    }
                                } else {
                                    if canChooseSingle {
                                        Button("Download just this video or track") {
                                            reset("Video")
                                            engine.run(["action":"metadata","source":source,"single":"yes"])
                                        }.foregroundStyle(purple)
                                    }
                                    Button(action:fetchInfo) {
                                        Label(engine.busy ? "Fetching media…" : hasPlaylist ? "Load playlist" : "Fetch media info",systemImage:engine.busy ? "waveform" : "magnifyingglass").symbolEffect(.variableColor,isActive:engine.busy && !reduced).font(.system(size:16,weight:.semibold))
                                            .frame(maxWidth:.infinity).frame(height:50).foregroundStyle(.white)
                                            .background(accent.gradient,in:RoundedRectangle(cornerRadius:12))
                                    }.buttonStyle(Lift())
                                    Text(MediaSite.match(link)?.name == "Spotify" ? "Select a recording on YouTube Music after loading the Spotify listing." : "Check available resolutions and audio tracks before downloading.").foregroundStyle(muted)
                                }
                            } else { localInput }
                            if engine.metadata != nil || (page != .download && file != nil && (image || engine.video != nil)) {
                                if page == .ringtone && (image || engine.audio == false) {
                                    Text("Choose a file with an audio track.")
                                } else if page == .compress && (image || kind != "Video") {
                                    Text("Choose a video for target-size compression. For JPEG compression, use Image tools.")
                                } else {
                                    if page == .edit,image,let file { CropCanvas(url:file,crop:$cropRect).panel() }
                                    settings
                                    if !image && page != .download { editing }
                                    estimateView
                                    destination
                                }
                            }
                        }.disabled(engine.busy)
                    }
                    if [.convert,.compress,.edit,.ringtone].contains(page) && file != nil && !image && engine.video == nil && !engine.busy {
                        Button("Retry media info") { selectFiles(files) }.foregroundStyle(purple)
                    }
                }.id(page)
                    .transition(reduced ? .identity : .opacity.combined(with:.offset(y:7)))
                    .animation(motion,value:link.isEmpty)
                    .animation(motion,value:engine.metadata?.title)
                    .animation(motion,value:engine.playlist?.title)
                    .animation(motion,value:trim)
                    .frame(maxWidth:820).padding(.horizontal,34).padding(.vertical,32).frame(maxWidth:.infinity)
            }
            .quickLookPreview($quickURL)
            .onChange(of:defaultFolder) { old,new in if folder == old { folder = new } }
            .onReceive(Timer.publish(every:0.8,on:.main,in:.common).autoconnect()) { _ in checkInput() }
            .onChange(of:engine.metadata != nil) { _,loaded in
                if loaded,let info = engine.metadata {
                    if engine.matchedURL != nil || !info.video { kind = "Audio"; mode = 1; format = "Original" }
                    else if !info.audio { mode = 2 }
                }
            }
            .onChange(of:engine.video) { _,value in
                if value == false { kind = "Audio"; mode = 1; format = page == .edit ? formats["Audio"]!.first { $0.uppercased() == sourceFormat } ?? "MP3" : "MP3" }
                if value == true { kind = "Video"; mode = engine.audio == false ? 2 : 0; format = page == .edit ? formats["Video"]!.first { $0.uppercased() == sourceFormat && $0 != "GIF" } ?? "MP4" : "MP4" }
                if value != nil && page == .ringtone && engine.audio == true {
                    kind = "Audio"
                    mode = 1
                    format = "M4R"
                    options.fade = 0.5
                }
            }
            .onChange(of:engine.busy) { _,busy in
                if !busy && (page == .edit || (page == .ringtone && engine.audio == true)) && engine.video != nil && options.openTimeline {
                    options.openTimeline = false
                    trim = true
                }
            }
            .onChange(of:trim) { _,enabled in
                if enabled && engine.timeline == nil { preview() }
                if !enabled { engine.timeline = nil; engine.discardPreview() }
            }
    }

    var localInput:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(page == .convert ? "File converter" : page.rawValue).font(.system(size:28,weight:.bold))
            Button {
                let picker = NSOpenPanel()
                picker.allowsMultipleSelection = page == .convert
                picker.allowedContentTypes = [.data]
                if picker.runModal() == .OK { selectFiles(picker.urls) }
            } label:{
                VStack(spacing:8) {
                    if image,let file {
                        LocalCover(path:file.path,width:112,height:82)
                    } else {
                        Image(systemName:file == nil ? "square.and.arrow.up" : "doc.fill").font(.system(size:26)).foregroundStyle(purple)
                    }
                    Text(files.count>1 ? "\(files.count) files · "+(file?.lastPathComponent ?? "") : file?.lastPathComponent ?? "Drop a file here or click to browse").lineLimit(1).fontWeight(.semibold)
                    Text(file == nil ? (page == .convert ? "Select multiple files of one type for batch conversion" : "Choose a local file") : "Choose another file  ·  "+kind+duration)
                        .font(.system(size:13)).foregroundStyle(muted)
                }.frame(maxWidth:.infinity).padding(23).background(hovering ? lilac : paper,in:RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).stroke(purple.opacity(0.55),style:StrokeStyle(lineWidth:1.4,dash:[6,5])))
            }.fileDrop(active:visible && !engine.busy,hovering:$hovering) { urls in
                selectFiles(urls)
            }
        }
    }
    func reset(_ category:String) {
        engine.clear()
        options = EditOptions()
        cropRect = CropCanvas.full
        selectedTrack = ""
        kind = category
        mode = kind=="Audio" ? 1 : 0
        quality = heights[0]
        format = page == .download ? "Original" : formats[kind]![0]
        trim = false
        start = ""
        end = ""
    }
    func select(_ url:URL) {
        file = url
        engine.message = ""
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension:ext)
        if type?.conforms(to:.image)==true || ["heic","heif","avif","webp","pdf","jxl"].contains(ext) {
            reset("Image")
            if ext=="png" && page != .edit { format = "JPG" }
        } else {
            reset(type?.conforms(to:.audio)==true || ["ogg","opus","flac","m4r","wma","mka"].contains(ext) ? "Audio" : "Video")
            engine.run(["action":"probe","source":url.path])
        }
    }
    var source:String { page == .download ? (engine.matchedURL ?? link.trimmingCharacters(in:.whitespacesAndNewlines)) : file?.path ?? "" }
    var hasPlaylist:Bool {
        if MediaSite.match(source)?.name=="Spotify" { return source.contains("/playlist/") || source.contains("/album/") }
        return MediaSite.match(source)?.name=="YouTube" && URLComponents(string:source)?.queryItems?.contains(where:{$0.name=="list"})==true
    }
    var canChooseSingle:Bool {
        guard hasPlaylist,let url = URL(string:source),MediaSite.match(source)?.name=="YouTube" else { return false }
        return url.path=="/watch" || url.host=="youtu.be" || url.path.hasPrefix("/shorts/")
    }
    func changeMatch() {
        let listing = engine.spotify
        reset("Video")
        engine.spotify = listing
        engine.message = ""
    }
    func fetchInfo() {
        guard !engine.busy else { return }
        guard MediaSite.match(source) != nil else {
            engine.failed = true
            engine.message = "Paste a video, post or track URL from Supported sites."
            return
        }
        if let selected = engine.matchedURL,engine.metadata != nil {
            let listing = engine.spotify
            reset("Audio")
            engine.spotify = listing
            engine.matchedURL = selected
            engine.run(["action":"metadata","source":selected])
        } else {
            reset("Video")
            engine.run(["action":"metadata","source":source])
        }
    }
    func preview() {
        guard !source.isEmpty else { return }
        if page != .download,let issue = MediaInput.issue(files) {
            engine.failed = true
            engine.message = issue
            return
        }
        engine.run(["action":"preview","source":source,"kind":kind,"remote":page == .download ? "yes":"no"])
    }
    var sourceQuality:Quality? {
        guard let info = engine.metadata else { return nil }
        let choices = mode == 1 ? info.tracks : info.qualities
        if selectedTrack == "smart" { return choices.first { (Int($0.id) ?? 0) <= 1080 } ?? choices.last }
        return choices.first { $0.id == selectedTrack } ?? choices.first
    }
    var sourceFormat:String {
        if let info = engine.metadata {
            if mode == 1 {
                if let label = sourceQuality?.label, let part = label.components(separatedBy:" · ").last, !part.isEmpty { return part }
                return info.sourceAudio ?? ""
            }
            return sourceQuality?.containers ?? info.sourceVideo ?? ""
        }
        let ext = file?.pathExtension.uppercased() ?? ""
        return ext == "JPEG" ? "JPG" : ext
    }
    var originalDetails:String {
        if engine.metadata != nil && mode == 1,let selected = sourceQuality { return selected.label }
        let details = engine.metadata == nil ? engine.details : (sourceQuality?.label ?? "")
        return [sourceFormat,details].filter { !$0.isEmpty }.joined(separator:"  ·  ")
    }
    func choiceLabel(_ value:String,title:String)->String {
        if title == "Format" {
            if value == "Original" && !sourceFormat.isEmpty { return "Original · "+sourceFormat }
            if page != .download && value.uppercased() == sourceFormat { return value+" · Original format" }
            if page != .download && !sourceFormat.isEmpty { return value+" · Convert" }
        }
        if title == "Quality" && value == heights[0] && engine.sourceHeight > 0 {
            return "Original · "+String(engine.sourceHeight)+"p"
        }
        return value
    }
    var settings:some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Output settings").font(.system(size:18,weight:.semibold))
            if !originalDetails.isEmpty {
                Text("Source  ·  "+originalDetails).font(.callout).foregroundStyle(muted)
            }
            if kind=="Video" && page != .compress {
                HStack(spacing:5) {
                    ForEach(0..<3,id:\.self) { i in
                        Button {
                            selectedTrack = ""
                            mode = i
                            format = page == .download ? "Original" : (i==1 ? "MP3" : "MP4")
                        } label:{
                            Label(modes[i],systemImage:["film","waveform","video"][i])
                                .font(.system(size:14,weight:.medium)).frame(maxWidth:.infinity).frame(height:38)
                                .foregroundStyle(mode==i ? purple : muted)
                                .background(mode==i ? paper : .clear,in:RoundedRectangle(cornerRadius:8))
                                .shadow(color:ink.opacity(mode==i ? 0.08 : 0),radius:3,y:1).contentShape(Rectangle())
                        }.disabled((engine.metadata?.audio ?? engine.audio) == false && i != 2)
                    }
                }.padding(4).background(bg,in:RoundedRectangle(cornerRadius:11)).overlay(RoundedRectangle(cornerRadius:11).stroke(line))
            }
            HStack(spacing:17) {
                if page == .ringtone { Text("M4R · AAC").fontWeight(.medium) } else if page == .compress { Text("MP4 · H.264").fontWeight(.medium) } else { dropdown("Format",(page == .download ? ["Original"] : []) + formats[outputKind]!.filter{ $0 != "GIF" || image || mode==2 },$format) }
                if let info = engine.metadata {
                    let choices = mode==1 ? info.tracks : info.qualities
                    VStack(alignment:.leading,spacing:8) {
                        Text(mode==1 ? "Source audio" : "Source quality").font(.system(size:13,weight:.medium)).foregroundStyle(muted)
                        Menu {
                            Button("Best available") { selectedTrack = "" }
                            if mode != 1 { Button("Smart · up to 1080p") { selectedTrack = "smart" } }
                            ForEach(choices) { option in
                                Button(option.label) { selectedTrack = option.id }
                            }
                        } label: { Text((selectedTrack=="smart" ? "Smart · " : selectedTrack.isEmpty ? "Best · " : "")+(sourceQuality?.label ?? "Available source")) }
                        .menuStyle(.borderlessButton).frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxWidth:.infinity)
                } else if outputKind=="Video" { dropdown("Quality",availableHeights,$quality) }
            }
            if page == .edit && !image && trim {
                Text("Matching the source format keeps its file type. Precise cuts may re-encode the media.").font(.caption).foregroundStyle(muted)
            }
            if format=="Original" {
                Text(trim ? "Precise cuts may require re-encoding." : "Keeps the source quality. Separate tracks are merged without re-encoding.")
                    .font(.callout).foregroundStyle(muted)
            }
            if format=="M4R" { Text("iPhone ringtone • Up to 30 seconds from the selected start.").foregroundStyle(muted) }
            if !image {
                Divider()
                HStack(spacing:11) {
                    Image(systemName:"scissors").foregroundStyle(muted)
                    Text("Trim "+outputKind.lowercased()).fontWeight(.medium)
                    Spacer()
                    if page == .ringtone { Text("30 s maximum").foregroundStyle(muted) }
                    else { Toggle("",isOn:$trim).toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(source.isEmpty) }
                }
                if trim {
                    if let timeline = engine.timeline {
                        Filmstrip(visible:visible,data:timeline,exportProgress:currentProgress,start:$start,end:$end,ringtone:format=="M4R")
                    } else if engine.busy {
                        Text(engine.seconds>0 ? "Preparing "+timestamp(engine.seconds)+" timeline…" : "Preparing timeline…").foregroundStyle(muted)
                    } else {
                        Button("Retry visual preview",action:preview).foregroundStyle(purple)
                    }
                    HStack {
                        Text("Start").foregroundStyle(muted)
                        TextField("0:00",text:$start).field()
                        Text("End").foregroundStyle(muted)
                        TextField("Full length",text:$end).field()
                    }.textFieldStyle(.plain)
                    if page == .download { Toggle("Use lossless trim when compatible",isOn:$options.lossless) }
                    Text("Use seconds or hh:mm:ss. Decimal seconds are supported.").font(.caption).foregroundStyle(muted)
                }
            }
        }.panel()
    }
    func dropdown(_ title:String,_ choices:[String],_ value:Binding<String>)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(.system(size:13,weight:.medium)).foregroundStyle(muted)
            Menu {
                ForEach(choices,id:\.self) { choice in
                    Button(choice=="M4R" ? "M4R · iPhone ringtone" : choiceLabel(choice,title:title)) { value.wrappedValue = choice }
                }
            } label:{
                HStack {
                    Text(choiceLabel(value.wrappedValue,title:title)).fontWeight(.medium)
                    Spacer()
                    Image(systemName:"chevron.down").font(.system(size:11,weight:.medium)).foregroundStyle(muted)
                }.field()
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity)
    }
    var destination:some View {
        VStack(spacing:20) {
            HStack(spacing:10) {
                Image(systemName:"folder").foregroundStyle(muted)
                Text("Save to").foregroundStyle(muted)
                Text(URL(fileURLWithPath:folder).lastPathComponent).fontWeight(.medium).lineLimit(1).help(folder)
                Spacer()
                Button("Change") {
                    let picker = NSOpenPanel()
                    picker.canChooseDirectories = true
                    picker.canChooseFiles = false
                    picker.canCreateDirectories = true
                    if picker.runModal() == .OK,let url = picker.url { folder = url.path }
                }.foregroundStyle(purple).fontWeight(.semibold)
            }.padding(.horizontal,4)
            Button(action:submit) {
                Label(buttonName,systemImage:page.icon).font(.system(size:16,weight:.semibold)).foregroundStyle(.white)
                    .frame(maxWidth:.infinity).frame(height:50)
                    .background(LinearGradient(colors:[accent,Color(red:0.48,green:0.28,blue:0.94)],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:12))
                    .shadow(color:purple.opacity(0.18),radius:6,y:4)
            }.buttonStyle(Lift())
        }.padding(.top,3)
    }
    func submit() {
        engine.failed = true
        engine.result = ""
        guard !source.isEmpty else { engine.message = page == .download ? "Paste a post or video link first." : "Choose a file first."; return }
        if page != .download, let issue = MediaInput.issue(files) { engine.message = issue; return }
        guard let a = parseTime(trim && !start.isEmpty ? start : "0"),let b = parseTime(trim && !end.isEmpty ? end : "0"),
              !trim || ((end.isEmpty || b>a) && (engine.timeline.map { a<$0.duration && b<=$0.duration+0.001 } ?? true)) else { engine.message = "Enter a valid time range with the end after the start."; return }
        var request:Recipe = ["action":page == .download ? "download" : "convert",
                    "source":source,"mode":image ? "image" : ["both","audio","silent"][mode],
                    "track":mode==1 ? selectedTrack : "",
                    "height":page == .download ? (mode==1 || selectedTrack.isEmpty ? "0" : selectedTrack) : (quality == heights[0] ? "0" : String(quality.dropLast())),
                    "format":format.lowercased(),"start":String(a),"end":String(b),"folder":folder]
        if page == .edit && image && cropRect != CropCanvas.full { request["cropRect"] = CropCanvas.encode(cropRect) }
        enqueueExport(&request)
    }
    func reveal(_ path:String)->some View {
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path)])
        }.foregroundStyle(purple)
    }
    var history:some View {
        let rows = MediaRow.visible(queue.historyRows(engine.history),expanded:expandedHistory) { $0 }
        return MediaList(rows:rows,visible:visible) {
            VStack(alignment:.leading,spacing:22) {
                HStack {
                    Text("History").font(.system(size:28,weight:.bold))
                    Spacer()
                    if !engine.history.isEmpty {
                        Button("Clear history") { selectedHistory = nil; queue.clearHistory() }.foregroundStyle(purple).help("Saved files are kept")
                    }
                }
                if engine.history.isEmpty {
                    Text("Your saved downloads and conversions will appear here.").foregroundStyle(muted)
                }
            }
        } cell: { row in
            if let title = row.title {
                PlaylistDisclosure(title:title,detail:"\(row.items.count) saved",expanded:expandedHistory.contains(row.id)) {
                    expandedHistory.formSymmetricDifference([row.id])
                }
            } else if let path = row.items.first {
                historyItem(path)
            }
        }.focusable().focused($historyFocused).onAppear { historyFocused = true }.onChange(of:visible) { _,on in historyFocused = on }.onKeyPress(.space) {
            if let path = selectedHistory ?? engine.history.first { quickURL = URL(fileURLWithPath:path) }
            return .handled
        }
    }
    private func historyItem(_ path:String) -> some View {
                HStack {
                    LocalCover(path:path,width:64,height:43)
                    Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1)
                    Spacer()
                    if FileManager.default.fileExists(atPath:path) {
                        Button("Quick Look") { quickURL = URL(fileURLWithPath:path) }.foregroundStyle(purple)
                        reveal(path)
                    }
                    else { Text("File unavailable").foregroundStyle(muted) }
                }.panel(15).contentShape(Rectangle()).onTapGesture { selectedHistory = path; historyFocused = true }
                    .overlay(RoundedRectangle(cornerRadius:17).stroke(selectedHistory == path ? purple : .clear))
    }
    var modules:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Modules").font(.system(size:28,weight:.bold))
                Spacer()
                Text(setup.diskLabel).foregroundStyle(muted).monospacedDigit()
                Button("Refresh") { setup.refresh() }.foregroundStyle(purple)
            }
            Text("Private tools for this Mac. Finish active jobs before updating. AI models may download on first use.").foregroundStyle(muted)
            ForEach(Module.allCases) { item in
                HStack(spacing:14) {
                    Image(systemName:"shippingbox").foregroundStyle(purple).font(.title2)
                    VStack(alignment:.leading,spacing:4) {
                        HStack {
                            Text(item.info.name).fontWeight(.semibold)
                            Text(setup.sizeLabel(item)).font(.caption).monospacedDigit().foregroundStyle(muted)
                        }
                        Text(item.info.reason).font(.callout).foregroundStyle(muted)
                    }
                    Spacer()
                    if item == .upscale && setup.versions[item] == nil {
                        Button(upscaler.isEmpty ? "Locate" : "Change folder") {
                            if let folder = chooseDirectory() {
                                let base = URL(fileURLWithPath:folder)
                                guard FileManager.default.isExecutableFile(atPath:base.appendingPathComponent("realesrgan-ncnn-vulkan").path),
                                      ["bin","param"].allSatisfy({FileManager.default.fileExists(atPath:base.appendingPathComponent("models/realesrgan-x4plus."+$0).path)}) else {
                                    engine.failed = true
                                    engine.message = "Select the folder containing realesrgan-ncnn-vulkan and its models subfolder."
                                    return
                                }
                                upscaler = folder
                            }
                        }.foregroundStyle(purple).disabled(engine.busy)
                    } else {
                        Text(setup.versions[item] ?? (item.required ? "Missing" : "Optional")).foregroundStyle(muted)
                    }
                    Button(setup.versions[item] == nil ? "Install" : "Update") { setup.begin(item) }
                        .foregroundStyle(purple).fontWeight(.semibold).frame(width:80,height:34)
                        .background(lilac,in:RoundedRectangle(cornerRadius:8)).disabled(WorkspaceEngines.busy || !queue.active.isEmpty)
                }.panel(15)
            }
        }
    }
}
