import SwiftUI
import UniformTypeIdentifiers

struct EditOptions {
    var openTimeline = true
    var preset = "Custom"
    var target = "20"
    var speed = 1.0
    var fade = 0.0
    var normalize = false
    var denoise = false
    var lossless = false
    var crop = "Original"
    var rotate = "0°"
    var flip = "None"
}

extension WorkspacePage {
    func checkInput() {
        guard visible,!setup.presented,setup.ready else { return }
        if page == .convert && !engine.busy && !queue.incoming.isEmpty {
            let urls = queue.incoming
            queue.incoming = []
            selectFiles(urls)
        }
        guard clipboard,NSApp.isActive,page == .download else { return }
        let board = NSPasteboard.general
        guard board.changeCount != pasteCount else { return }
        pasteCount = board.changeCount
        suggested = ""
        guard let raw = board.string(forType:.string)?.trimmingCharacters(in:.whitespacesAndNewlines),
              raw.count<4096,MediaSite.match(raw) != nil else { return }
        suggested = raw
    }
    func selectFiles(_ urls:[URL]) {
        if let issue = MediaInput.issue(urls) {
            engine.failed = true
            engine.message = issue
            return
        }
        guard let first = urls.first else { return }
        func category(_ url:URL)->String {
            let ext = url.pathExtension.lowercased()
            let type = UTType(filenameExtension:ext)
            if type?.conforms(to:.image)==true || ["pdf","heic","heif","avif","webp","jxl"].contains(ext) { return "image" }
            if type?.conforms(to:.audio)==true || ["ogg","opus","flac","m4r","wma","mka"].contains(ext) { return "audio" }
            return "video"
        }
        guard urls.allSatisfy({$0.isFileURL && category($0)==category(first)}),page == .convert || urls.count==1 else {
            engine.message = "Use Converter for batches. Choose all images, all video or all audio."
            engine.failed = true
            return
        }
        files = urls
        select(first)
    }
    var availableHeights:[String] {
        heights.filter { $0==heights[0] || engine.sourceHeight==0 || (Int($0.dropLast()) ?? 0)<=engine.sourceHeight }
    }
    var currentProgress:Double? {
        queue.jobs.first(where:{$0.rendering && $0.active && $0.recipe["source"]==source})?.progress
    }
    var editing:some View {
        VStack(alignment:.leading,spacing:16) {
            if page == .compress {
                HStack {
                    Text("Target size").font(.headline)
                    Spacer()
                    TextField("20",text:$options.target).textFieldStyle(.roundedBorder).frame(width:90)
                    Text("MB")
                }
                Text("Two-pass H.264 encoding aims slightly below the target. Actual size varies.").foregroundStyle(muted).font(.callout)
            }
            if page != .ringtone { HStack {
                Text("Preset").fontWeight(.semibold)
                Spacer()
                Menu(options.preset) {
                    ForEach(presets,id:\.self) { preset in
                        Button(preset) { apply(preset) }
                    }
                }.frame(width:190)
            } }
            if mode != 1 {
                HStack {
                    dropdown("Center crop",["Original","Square","Vertical 9:16","Wide 16:9"],$options.crop)
                    dropdown("Rotate",["0°","90°","180°","270°"],$options.rotate)
                    dropdown("Flip",["None","Horizontal","Vertical"],$options.flip)
                }
            }
            HStack {
                Text("Speed")
                Slider(value:$options.speed,in:0.5...2,step:0.05)
                Text(String(format:"%.2f×",options.speed)).monospacedDigit()
            }
            if mode != 2 && engine.audio != false && format != "GIF" {
                HStack {
                    Toggle("Normalize loudness",isOn:$options.normalize)
                    Spacer()
                    Toggle("Reduce noise",isOn:$options.denoise)
                }
                HStack {
                    Text("Fade in & out")
                    Slider(value:$options.fade,in:0...10,step:0.25)
                    Text(String(format:"%.2f s",options.fade)).monospacedDigit()
                }
            }
            if trim && page != .compress && page != .ringtone {
                Toggle("Use lossless trim when compatible",isOn:$options.lossless)
                Text("Reelholt re-encodes for precise cuts between keyframes, resizing or effects.").font(.callout).foregroundStyle(muted)
            }
        }.panel()
    }
    var presets:[String] {
        if kind=="Audio" { return ["Custom","iPhone ringtone","Podcast"] }
        var names = ["Custom","WhatsApp","Instagram Reels","Discord","YouTube","iPhone"]
        if engine.audio != false && page != .compress { names.append("iPhone ringtone") }
        return names
    }
    func apply(_ preset:String) {
        options = EditOptions()
        options.openTimeline = false
        options.preset = preset
        quality = heights[0]
        mode = kind=="Audio" ? 1 : engine.audio == false ? 2 : 0
        format = mode==1 ? "MP3":"MP4"
        switch preset {
        case "WhatsApp":quality = "720p"; options.target = "15"
        case "Discord":quality = "720p"; options.target = "9"
        case "YouTube":quality = "2160p"
        case "Instagram Reels":options.crop = "Vertical 9:16"; quality = "2160p"
        case "iPhone":quality = "1080p"
        case "iPhone ringtone":
            mode = 1
            format = "M4R"
            trim = true
            options.fade = 0.5
        case "Podcast":options.normalize = true; options.denoise = true
        default:break
        }
        if !availableHeights.contains(quality) { quality = heights[0] }
    }
    var estimatedBytes:Int64 {
        let a = trim ? parseTime(start) ?? 0 : 0
        let b = trim ? parseTime(end) ?? engine.seconds : engine.seconds
        var length = max(0,b-a)/options.speed
        if format=="M4R" { length = min(30,length) }
        if page == .compress {
            guard let mb = Double(options.target),mb.isFinite,mb>0,mb<1e7 else { return 0 }
            return Int64(mb*1e6)
        }
        if image { return 0 }
        let smartHeight = engine.metadata?.qualities.compactMap{Int($0.id)}.first(where:{$0<=1080})
        let height = selectedTrack=="smart" ? (smartHeight ?? 0) : Int(page == .download ? selectedTrack : String(quality.dropLast())) ?? 0
        let size = engine.metadata?.bytes ?? file.map(fileBytes) ?? 0
        let bitrate:Double
        if mode==1 {
            bitrate = ["WAV":1536,"AIFF":1536,"FLAC":900,"OGG":96,"Opus":96][format] ?? 192
        } else if height>0 {
            bitrate = max(180,4500*pow(Double(height)/1080,1.7))+(mode==2 ? 0 : 128)
        } else if size>0 && engine.seconds>0 {
            bitrate = Double(size)*8/engine.seconds/1000
        } else { bitrate = 4600 }
        let estimate = bitrate*length*125
        return estimate.isFinite && estimate>0 && estimate<1e17 ? Int64(estimate) : 0
    }
    @ViewBuilder var estimateView:some View {
        if estimatedBytes>0 {
            HStack {
                Image(systemName:"internaldrive")
                if let file { Text("Original "+bytes(fileBytes(file))); Spacer() }
                Text((page == .compress ? "Target " : "Estimated ")+bytes(estimatedBytes)+(files.count>1 ? " · first file" : "")).fontWeight(.medium)
            }.foregroundStyle(muted).font(.callout)
        }
    }
    func enqueueExport(_ request:inout Recipe) {
        engine.failed = false
        engine.message = ""
        request["estimate"] = String(estimatedBytes)
        if page == .download {
            if selectedTrack=="smart" { request["smart"] = "yes"; request["height"] = "0" }
            request["lossless"] = options.lossless ? "yes":"no"
            request["manifest"] = engine.manifest
            request["label"] = engine.metadata.map { (engine.matchedURL == nil ? "" : "YouTube Music · ")+$0.title }
            request["artwork"] = engine.metadata?.thumbnail
            request["downloadBytes"] = String(engine.metadata?.bytes ?? 0)
            queue.enqueue([request])
            return
        }
        if page == .compress {
            guard estimatedBytes>0 else { engine.failed = true; engine.message = "Enter a positive size in MB."; return }
            request["target"] = options.target
        }
        if mode != 1 {
            request["crop"] = options.crop
            request["rotate"] = options.rotate
            request["flip"] = options.flip
        }
        if mode != 2 {
            request["normalize"] = options.normalize ? "yes":"no"
            request["denoise"] = options.denoise ? "yes":"no"
            request["fade"] = String(options.fade)
        }
        request["speed"] = String(options.speed)
        request["lossless"] = options.lossless ? "yes":"no"
        let template = request
        queue.enqueue(files.map { url in
            var job = template
            job["source"] = url.path
            if files.count>1 { job["estimate"] = String(fileBytes(url)) }
            return job
        })
    }
}
