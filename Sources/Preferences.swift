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
    @State private var usage = ""
    @State private var warning = ""
    var body:some View {
        Text("Settings").font(.system(size:28,weight:.bold))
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
