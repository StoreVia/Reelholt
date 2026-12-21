import SwiftUI
import UserNotifications
import Carbon.HIToolbox

func adaptive(_ light:NSColor,_ dark:NSColor)->Color {
    Color(nsColor:NSColor(name:nil) { $0.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light })
}
let paper = adaptive(.white,NSColor(white:0.15,alpha:1))
let accent = Color(red:0.39,green:0.28,blue:0.91)

final class Shortcuts {
    static let shared = Shortcuts()
    private var keys = [EventHotKeyRef]()
    private var handler:EventHandlerRef?
    func register(_ enabled:Bool)->Bool {
        for key in keys { UnregisterEventHotKey(key) }
        keys = []
        guard enabled else { return true }
        if handler == nil {
            var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(),{ _,event,_ in
                var id = EventHotKeyID()
                guard let event,GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id)==noErr,id.signature==0x464C5558 else { return OSStatus(eventNotHandledErr) }
                NSApp.activate(ignoringOtherApps:true)
                NSApp.windows.first(where:{$0.canBecomeMain})?.makeKeyAndOrderFront(nil)
                WorkList.shared.jump = id.id==1 ? .download : .queue
                return noErr
            },1,&type,nil,&handler)
        }
        for (i,code) in [kVK_ANSI_D,kVK_ANSI_Q].enumerated() {
            var key:EventHotKeyRef?
            let id = EventHotKeyID(signature:0x464C5558,id:UInt32(i+1))
            guard RegisterEventHotKey(UInt32(code),UInt32(controlKey|optionKey|cmdKey),id,GetApplicationEventTarget(),0,&key)==noErr,let key else {
                _ = register(false)
                return false
            }
            keys.append(key)
        }
        return true
    }
}

struct Preferences:View {
    @ObservedObject var queue:WorkList
    @AppStorage("theme") var theme = "System"
    @AppStorage("parallel") var parallel = 2
    @AppStorage("threads") var threads = 4
    @AppStorage("hardware") var hardware = true
    @AppStorage("awake") var awake = true
    @AppStorage("clipboard") var clipboard = false
    @AppStorage("notifications") var notifications = false
    @AppStorage("duplicates") var duplicates = true
    @AppStorage("recover") var recover = false
    @AppStorage("hotkeys") var hotkeys = false
    @AppStorage("folder") var folder = NSHomeDirectory()+"/Downloads"
    @State private var showUpdates = false
    @State private var usage = ""
    @State private var warning = ""
    var body:some View {
        HStack {
            Text("Settings").font(.system(size:28,weight:.bold))
            Spacer()
            Button { showUpdates = true } label:{
                Label("Check for Updates",systemImage:"arrow.triangle.2.circlepath")
                    .fontWeight(.medium).padding(.horizontal,14).padding(.vertical,9)
                    .foregroundStyle(purple).background(lilac,in:RoundedRectangle(cornerRadius:10))
            }
        }.sheet(isPresented:$showUpdates) { UpdateScreen() }
        VStack(alignment:.leading,spacing:16) {
            Picker("Appearance",selection:$theme) {
                ForEach(["System","Light","Dark"],id:\.self) { Text($0) }
            }.pickerStyle(.segmented)
            Toggle("Suggest copied social links while Reelholt is active",isOn:$clipboard)
            Toggle("Skip duplicate downloads",isOn:$duplicates)
            Toggle("Notify me when exports finish",isOn:$notifications).onChange(of:notifications) { _,on in
                if on {
                    UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { allowed,_ in
                        DispatchQueue.main.async {
                            if !allowed { notifications = false; warning = "Allow Reelholt notifications in System Settings." }
                        }
                    }
                }
            }
            Toggle("Global shortcuts while Reelholt is open",isOn:$hotkeys).onChange(of:hotkeys) { _,on in
                if !Shortcuts.shared.register(on) { hotkeys = false; warning = "A shortcut is already in use." }
            }
            Text("⌃⌥⌘D   Downloader       ⌃⌥⌘Q   Queue").foregroundStyle(muted)
            if !warning.isEmpty { Text(warning).foregroundStyle(.orange) }
        }.panel()
        VStack(alignment:.leading,spacing:16) {
            Text("Performance").font(.headline)
            Stepper("Concurrent jobs     \(parallel)",value:$parallel,in:1...4).onChange(of:parallel) { _,_ in queue.pump() }
            Stepper("FFmpeg threads per job     \(threads)",value:$threads,in:1...max(4,ProcessInfo.processInfo.processorCount))
            Toggle("Use Apple hardware encoding when available",isOn:$hardware)
            Toggle("Prevent idle sleep during exports",isOn:$awake).onChange(of:awake) { _,_ in queue.pump() }
            Text("Target-size compression uses two software passes. Paused jobs reserve their slot.").font(.callout).foregroundStyle(muted)
        }.panel()
        VStack(alignment:.leading,spacing:14) {
            Text("Storage & recovery").font(.headline)
            HStack {
                Text(folder).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Change") { if let path = chooseDirectory() { folder = path } }.foregroundStyle(purple)
            }
            Text(usage).foregroundStyle(muted)
            Toggle("Offer to restart interrupted jobs after a crash",isOn:$recover).onChange(of:recover) { _,_ in queue.persist() }
            Text("Stores job settings, original file paths and source links until completion or normal quit. Partial media is discarded. Restarting runs the job again.").font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
        }.panel().task(id:folder) {
            while !Task.isCancelled {
                let path = folder
                usage = await Task.detached {
                    let fm = FileManager.default
                    let cache = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/local.flux.media")
                    let files = fm.enumerator(at:cache,includingPropertiesForKeys:[.fileSizeKey])
                    var total:Int64 = 0
                    while let url = files?.nextObject() as? URL { total += fileBytes(url) }
                    let free = (try? fm.attributesOfFileSystem(forPath:path)[.systemFreeSize] as? NSNumber)?.int64Value
                    return bytes(total)+" temporary cache  ·  "+(free.map{bytes($0)+" available"} ?? "Folder unavailable")
                }.value
                try? await Task.sleep(for:.seconds(3))
            }
        }
    }
}
func chooseDirectory()->String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url?.path : nil
}

struct AppRelease:Decodable {
    struct Asset:Decodable {
        let name:String
        let size:Int64
    }
    let tag_name:String
    let draft:Bool
    let prerelease:Bool
    let assets:[Asset]

    static let installed = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
    static let releases = URL(string:"https://github.com/StoreVia/Reelholt/releases")!
    var version:String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    var notes:URL { Self.releases.appendingPathComponent("tag").appendingPathComponent(tag_name) }
    var installer:(url:URL,size:Int64)? {
        let name = "Reelholt-\(version)-\(Runtime.arch).dmg"
        guard let asset = assets.first(where:{ $0.name == name && $0.size > 0 }) else { return nil }
        return (Self.releases.appendingPathComponent("download").appendingPathComponent(tag_name).appendingPathComponent(name),asset.size)
    }

    static func components(_ version:String) throws -> [Int] {
        let pieces = version.split(separator:".",omittingEmptySubsequences:false)
        guard (2...3).contains(pieces.count) else { throw URLError(.cannotParseResponse) }
        var parts = try pieces.map { piece -> Int in
            guard piece.allSatisfy({ $0.isASCII && $0.isNumber }),let value = Int(piece) else {
                throw URLError(.cannotParseResponse)
            }
            return value
        }
        if parts.count == 2 { parts.append(0) }
        return parts
    }

    func isNewer(than installed:String) throws -> Bool {
        guard !draft,!prerelease else { throw URLError(.cannotParseResponse) }
        return try Self.components(installed).lexicographicallyPrecedes(Self.components(version))
    }

    static func latest() async throws -> Self {
        let endpoint = URL(string:"https://api.github.com/repos/StoreVia/Reelholt/releases/latest")!
        var request = URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
        request.setValue("Reelholt/"+installed,forHTTPHeaderField:"User-Agent")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard let http = response as? HTTPURLResponse,http.statusCode == 200,
              http.url?.host == "api.github.com",http.url?.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Self.self,from:data)
    }
}

struct UpdateScreen:View {
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    @State private var state = Status.checking
    private enum Status {
        case checking, current(AppRelease), available(AppRelease), failed
    }

    var body:some View {
        VStack(spacing:16) {
            Image(nsImage:NSApp.applicationIconImage).resizable().scaledToFit().frame(width:72,height:72)
            Text("Software Update").font(.title.bold())
            Text("Installed · Reelholt "+AppRelease.installed).foregroundStyle(muted)
            Divider()
            switch state {
            case .checking:
                ProgressView().controlSize(.small)
                Text("Checking GitHub for updates…")
            case .current(let release):
                Label("You’re up to date",systemImage:"checkmark.circle.fill").font(.headline).foregroundStyle(.green)
                Text("Latest stable version · "+release.version)
                Link("Release notes",destination:release.notes)
            case .available(let release):
                Text("Reelholt "+release.version+" is available").font(.headline)
                if let installer = release.installer {
                    Link(destination:installer.url) {
                        Label("Download update · "+bytes(installer.size),systemImage:"arrow.down.circle")
                            .padding(.horizontal,18).padding(.vertical,10).foregroundStyle(.white)
                            .background(accent,in:RoundedRectangle(cornerRadius:10))
                    }
                    Text("Open the downloaded disk image, quit Reelholt, then replace the app in Applications.").foregroundStyle(muted)
                } else {
                    Text("No installer for this Mac is listed yet. Check the release page or try again later.")
                }
                Link("Release notes",destination:release.notes)
            case .failed:
                Label("Couldn’t check for updates",systemImage:"exclamationmark.triangle").font(.headline)
                Text("Check your connection or try again later.").foregroundStyle(muted)
                Link("View releases on GitHub",destination:AppRelease.releases)
            }
            Divider()
            HStack {
                if case .checking = state {} else {
                    Button("Check Again") { state = .checking; attempt += 1 }.foregroundStyle(purple)
                }
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
            }
        }.padding(26).frame(width:430).multilineTextAlignment(.center).tint(purple)
        .task(id:attempt) {
            do {
                let release = try await AppRelease.latest()
                try Task.checkCancellation()
                state = try release.isNewer(than:AppRelease.installed) ? .available(release) : .current(release)
            } catch {
                if !Task.isCancelled { state = .failed }
            }
        }
    }
}
