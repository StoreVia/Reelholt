import SwiftUI
import AppKit

enum Module: String, CaseIterable, Identifiable {
    case node, python, downloader, ffmpeg, webp, aria2, whisper, demucs, upscale
    var id: String { rawValue }
    var required: Bool { ![.aria2,.whisper,.demucs,.upscale].contains(self) }
    var downloadMB: Int {
        switch self {
        case .node: return 50
        case .python: return 25
        case .downloader: return 10
        case .ffmpeg: return Runtime.arch == "arm64" ? 24 : 30
        case .webp: return 5
        case .aria2: return 3
        case .whisper: return 220
        case .demucs: return 175
        case .upscale: return 50
        }
    }
    var info: (name:String, reason:String, files:[String]) {
        switch self {
        case .node: return ("Node.js","Runs JavaScript to resolve YouTube and YouTube Music links.",["bin/node"])
        case .python: return ("Python","Runs the media engine and coordinates queued jobs.",["bin/python3"])
        case .downloader: return ("yt-dlp","Reads playlists and formats, then downloads audio and video.",["lib/yt_dlp/__init__.py","lib/certifi/cacert.pem"])
        case .ffmpeg: return ("FFmpeg + FFprobe","Reads metadata, trims, merges and converts media.",["bin/ffmpeg","bin/ffprobe"])
        case .webp: return ("Pillow","Encodes images in WebP format.",["lib/PIL/__init__.py"])
        case .aria2: return ("aria2","Speeds up compatible downloads with parallel connections.",["bin/aria2c"])
        case .whisper: return ("Whisper","Transcribes speech into subtitles on this Mac.",["lib/whisper/__init__.py"])
        case .demucs: return ("Demucs","Separates vocals from background music.",["lib/demucs/__init__.py","lib/numpy/__init__.py"])
        case .upscale: return ("Real-ESRGAN","Enlarges images up to 4× using a local model.",["realesrgan-ncnn-vulkan","models/realesrgan-x4plus.bin","models/realesrgan-x4plus.param"])
        }
    }
    var version: String? {
        let dir = Runtime.root.appendingPathComponent(rawValue)
        let fm = FileManager.default
        guard let value = try? String(contentsOf:dir.appendingPathComponent("version"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines),
              !value.isEmpty, info.files.allSatisfy({ file in
                  let path = dir.appendingPathComponent(file).path
                  return file.hasPrefix("bin/") || file == "realesrgan-ncnn-vulkan" ? fm.isExecutableFile(atPath:path) : fm.isReadableFile(atPath:path)
              }) else { return nil }
        return value
    }
}

enum Runtime {
    #if arch(arm64)
    static let arch = "arm64"
    #else
    static let arch = "x86_64"
    #endif
    #if REELHOLT_TEST
    static let root = URL(fileURLWithPath:ProcessInfo.processInfo.environment["REELHOLT_TEST_ROOT"]!)
    #else
    static let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("Reelholt/Runtime-v1/"+arch)
    #endif
    static func environment(installing:Bool = false) -> [String:String] {
        var env = ProcessInfo.processInfo.environment.filter { key,_ in
            !["PYTHON","NODE_","NVM_","PIP_","DYLD_","HOMEBREW","BASH_ENV","VIRTUAL_ENV","FFMPEG_"].contains(where:key.hasPrefix)
        }
        env["REELHOLT_TOOLS"] = root.path
        let system = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = installing ? system : ["node","python","ffmpeg","aria2"].map { root.path+"/"+$0+"/bin" }.joined(separator:":")+":"+system
        if !installing { env["SSL_CERT_FILE"] = root.path+"/downloader/lib/certifi/cacert.pem" }
        return env
    }
}

final class RuntimeSetup: ObservableObject {
    static let shared = RuntimeSetup()
    @Published var presented = false
    @Published var versions = [Module:String]()
    @Published var selection = Set(Module.allCases.filter { $0.required || $0 == .aria2 })
    @Published var current: Module?
    @Published var failure: Module?
    @Published var detail = ""
    @Published var fraction: Double?
    @Published var stopping = false
    @Published var paused = false
    @Published var single: Module?
    private var writer: FileHandle?
    private var quitting: (() -> Void)?
    var ready: Bool { Module.allCases.allSatisfy { !$0.required || versions[$0] != nil } }
    var pending: [Module] { Module.allCases.filter { selection.contains($0) && (versions[$0] == nil || single == $0) } }

    @Published private(set) var diskBytes = [Module:Int64]()
    @Published private var scanFailed = false
    private var scan = UUID()
    var selectedMB: Int { single?.downloadMB ?? selection.reduce(0) { $0 + $1.downloadMB } }
    var totalBytes: Int64? {
        guard versions.keys.allSatisfy({ diskBytes[$0] != nil }) else { return nil }
        return versions.keys.reduce(0) { $0 + (diskBytes[$1] ?? 0) }
    }
    var diskLabel: String {
        totalBytes.map { ByteCountFormatter.string(fromByteCount:$0,countStyle:.file) + " on disk" } ?? (scanFailed ? "Disk usage unavailable" : "Checking disk usage…")
    }
    func sizeLabel(_ item:Module) -> String {
        if versions[item] == nil || (single == item && pending.contains(item)) {
            return "≈ \(item.downloadMB) MB download"
        }
        guard let bytes = diskBytes[item] else { return scanFailed ? "Size unavailable" : "Checking size…" }
        return ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) + " on disk"
    }
    func refresh(changed:Module? = nil) {
        versions = Dictionary(uniqueKeysWithValues:Module.allCases.compactMap { item in item.version.map { (item,$0) } })
        let id = UUID()
        scan = id
        scanFailed = false
        if let changed { diskBytes[changed] = nil }
        else { diskBytes = [:] }
        let missing = versions.keys.filter { diskBytes[$0] == nil }
        guard !missing.isEmpty else { return }
        DispatchQueue.global(qos:.utility).async {
            let task = Process(), output = Pipe()
            task.executableURL = URL(fileURLWithPath:"/usr/bin/du")
            task.currentDirectoryURL = Runtime.root
            task.arguments = ["-sk"] + missing.map { $0.rawValue }
            task.standardOutput = output
            var result = [Module:Int64]()
            if (try? task.run()) != nil {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                if task.terminationStatus == 0 {
                    for line in String(decoding:data,as:UTF8.self).split(separator:"\n") {
                        let parts = line.split(whereSeparator:{ $0.isWhitespace })
                        if parts.count == 2, let kb = Int64(parts[0]), let item = Module(rawValue:String(parts[1])) {
                            result[item] = kb * 1024
                        }
                    }
                }
            }
            let measured = result
            DispatchQueue.main.async {
                guard self.scan == id else { return }
                self.diskBytes.merge(measured) { _,new in new }
                self.scanFailed = measured.count != missing.count
            }
        }
    }
    func begin(_ item:Module? = nil) {
        guard current == nil, !presented else { return }
        refresh()
        guard item != nil || !ready else { return }
        single = item
        if let item { selection = [item] }
        else { selection = Set(Module.allCases.filter { versions[$0] == nil && ($0.required || $0 == .aria2) }) }
        presented = true
        next()
    }
    func stop() {
        stopping = true
        try? writer?.close()
        writer = nil
    }
    func shutdown(_ done:@escaping () -> Void) {
        guard current != nil else { done(); return }
        quitting = done
        stop()
    }
    func next() {
        guard current == nil else { return }
        failure = nil
        paused = false
        fraction = nil
        guard let item = pending.first else { detail = "Selected tools are ready."; return }
        current = item
        detail = "Preparing "+item.info.name+"…"
        do {
            try FileManager.default.createDirectory(at:Runtime.root,withIntermediateDirectories:true)
            let resources = Bundle.main.resourceURL!
            let task = Process(), input = Pipe(), output = Pipe()
            task.executableURL = resources.appendingPathComponent("setup-runner")
            task.arguments = [resources.appendingPathComponent("bootstrap.sh").path,item.rawValue,Runtime.root.path,Runtime.arch,resources.path]
            task.environment = Runtime.environment(installing:true)
            task.standardInput = input
            task.standardOutput = output
            task.standardError = output
            try task.run()
            writer = input.fileHandleForWriting
            DispatchQueue.global(qos:.utility).async {
                var buffer = Data()
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    buffer.append(data)
                    while let end = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                        let line = String(decoding:buffer[..<end],as:UTF8.self).trimmingCharacters(in:.whitespaces)
                        buffer.removeSubrange(...end)
                        guard !line.isEmpty else { continue }
                        RunLoop.main.perform(inModes:[.default,.modalPanel,.eventTracking]) {
                            if line.hasSuffix("%"), let number = Double(line.split(separator:" ").last!.dropLast()) {
                                self.fraction = min(1,max(0,number/100))
                            } else if !line.hasPrefix("#") {
                                self.detail = String(line.suffix(300))
                                self.fraction = nil
                            }
                        }
                    }
                }
                task.waitUntilExit()
                RunLoop.main.perform(inModes:[.default,.modalPanel,.eventTracking]) {
                    self.finish(item,success:task.terminationStatus == 0)
                }
            }
        } catch {
            detail = error.localizedDescription
            finish(item,success:false)
        }
    }
    private func finish(_ item:Module,success:Bool) {
        writer = nil
        current = nil
        fraction = nil
        refresh(changed:item)
        let cancelled = stopping
        stopping = false
        if let done = quitting { quitting = nil; done(); return }
        if success && versions[item] != nil {
            if single != nil { selection.remove(item) }
            if !cancelled || pending.isEmpty { next(); return }
        }
        paused = cancelled
        if cancelled { detail = "Setup stopped. Completed tools are saved." }
        failure = pending.first ?? item
    }
}

struct SetupSheet: View {
    @ObservedObject var setup: RuntimeSetup
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(setup.single?.info.name ?? "Set up Reelholt").font(.title2.bold())
            Text("Reelholt keeps its own tools on this Mac. Your system installations stay unchanged.").foregroundStyle(.secondary)
            HStack {
                Text("Selected download ≈ \(setup.selectedMB) MB")
                Spacer()
                Text(setup.diskLabel)
            }.font(.callout.weight(.medium)).monospacedDigit()
            ScrollView {
                VStack(alignment:.leading,spacing:11) {
                    ForEach(Module.allCases.filter { setup.single == nil || $0 == setup.single }) { item in
                        if item == .aria2 && setup.single == nil {
                            Divider()
                            Text("Optional tools · AI downloads can take several GB. Speech and music models download on first use.").font(.callout).foregroundStyle(.secondary)
                        }
                        HStack(spacing:12) {
                            if setup.current == item {
                                ProgressView().controlSize(.small).frame(width:20)
                            } else if setup.failure == item {
                                Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange).frame(width:20)
                            } else if setup.versions[item] != nil && !setup.pending.contains(item) {
                                Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).frame(width:20)
                            } else if item.required || setup.single != nil {
                                Image(systemName:"circle").foregroundStyle(.secondary).frame(width:20)
                            } else {
                                Toggle(item.info.name,isOn:Binding(get:{setup.selection.contains(item)},set:{ selected in
                                    if selected { setup.selection.insert(item) } else { setup.selection.remove(item) }
                                })).toggleStyle(.checkbox).labelsHidden().frame(width:20)
                            }
                            VStack(alignment:.leading,spacing:2) {
                                Text(item.info.name).fontWeight(.semibold)
                                Text(item.info.reason).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment:.trailing,spacing:2) {
                                Text(setup.sizeLabel(item)).monospacedDigit()
                                if let version = setup.versions[item] { Text(version).foregroundStyle(.secondary) }
                            }.font(.caption).fixedSize(horizontal:true,vertical:false)
                        }
                    }
                }
            }.frame(height:setup.single == nil ? 410 : 62)
            if let item = setup.current {
                Text(setup.stopping ? "Stopping installer…" : "Installing \(item.info.name) · \(setup.pending.count) remaining").fontWeight(.medium)
                if let value = setup.fraction {
                    HStack {
                        ProgressView(value:value)
                        Text(value,format:.percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                }
                else { ProgressView().progressViewStyle(.linear) }
            } else if let failed = setup.failure {
                Text(setup.paused ? "Setup paused" : "Couldn’t finish \(failed.info.name)").foregroundStyle(.orange)
            } else {
                ProgressView(value:setup.pending.isEmpty ? 1.0 : 0.0)
            }
            Text(setup.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(setup.detail).textSelection(.enabled)
            HStack {
                if !setup.ready { Button("Quit") { NSApp.terminate(nil) } }
                Spacer()
                if setup.current != nil {
                    Button("Stop") { setup.stop() }.disabled(setup.stopping)
                } else {
                    if let failed = setup.failure, !failed.required, setup.single == nil {
                        Button("Skip") { setup.selection.remove(failed); setup.next() }
                    }
                    if setup.ready {
                        Button(setup.pending.isEmpty ? "Done" : "Close") { setup.presented = false }.keyboardShortcut(.defaultAction)
                    }
                    if !setup.pending.isEmpty { Button(setup.paused ? "Resume" : setup.failure == nil ? "Install selected" : "Retry") { setup.next() }.buttonStyle(.borderedProminent) }
                }
            }.buttonStyle(.bordered)
        }.padding(24).frame(width:650).foregroundStyle(.primary).interactiveDismissDisabled()
    }
}
