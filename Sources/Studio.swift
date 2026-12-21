import SwiftUI
import UniformTypeIdentifiers

struct CompareImages:View {
    let source,output:String
    @State private var fraction = 0.5
    var body:some View {
        if let before = NSImage(contentsOfFile:source),let after = NSImage(contentsOfFile:output) {
            GeometryReader { geo in
                ZStack(alignment:.leading) {
                    Image(nsImage:after).resizable().scaledToFit().frame(width:geo.size.width,height:180)
                    Image(nsImage:before).resizable().scaledToFit().frame(width:geo.size.width,height:180)
                        .mask(alignment:.leading) { Rectangle().frame(width:geo.size.width*fraction) }
                    Rectangle().fill(purple).frame(width:2).offset(x:geo.size.width*fraction)
                }
            }.frame(height:180)
            HStack {
                Text("Before · "+bytes(fileBytes(URL(fileURLWithPath:source))))
                Slider(value:$fraction)
                Text("After · "+bytes(fileBytes(URL(fileURLWithPath:output))))
            }.font(.callout)
        }
    }
}

struct Swatches:View {
    let path:String
    var body:some View {
        let colors = (try? String(contentsOfFile:path,encoding:.utf8))?.components(separatedBy:"\n") ?? []
        HStack {
            ForEach(colors,id:\.self) { hex in
                let n = Int(hex.dropFirst(),radix:16) ?? 0
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(hex,forType:.string)
                } label:{
                    VStack {
                        RoundedRectangle(cornerRadius:6).fill(Color(red:Double(n>>16)/255,green:Double(n>>8 & 255)/255,blue:Double(n & 255)/255)).frame(height:34)
                        Text(hex).font(.caption2)
                    }
                }.help("Copy "+hex)
            }
        }
    }
}

struct Studio:View {
    @ObservedObject var queue:WorkList
    let page:Page
    @Binding var folder:String
    @State private var selected = ""
    @State private var crop = CropCanvas.full
    @State private var inputs = [URL]()
    @State private var drafts = [String:([URL],URL?)]()
    @State private var extra:URL?
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var interval = "30"
    @State private var time = "0"
    @State private var pixels = "1280"
    @State private var quality = 80.0
    @State private var error = ""
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    var tools:[String] {
        switch page {
        case .images:return ["Crop image","Compress images","Resize images","Strip metadata","Color palette","Images to PDF","PDF to images"]
        case .ai:return ["Remove background","Replace background","Auto subtitles","Separate vocals","AI upscale"]
        default:return ["Merge video","Merge audio","Split clips","Extract frame","Replace audio","Embed subtitles","Extract subtitles","Edit tags"]
        }
    }
    var tool:String { selected.isEmpty ? tools[0] : selected }
    var combine:Bool { ["Merge video","Merge audio","Images to PDF"].contains(tool) }
    var extraTitle:String? { ["Replace audio":"Audio track","Embed subtitles":"Subtitle file","Replace background":"Background image","Edit tags":"Cover image (optional)"][tool] }
    var hint:String {
        switch tool {
        case "Auto subtitles":return "Whisper creates an SRT file. Install it in Modules first. The base model downloads on first use."
        case "Separate vocals":return "Demucs creates separate vocal and instrumental WAV files. The model downloads on first use."
        case "AI upscale":return "Enlarge images 4× using the local Real-ESRGAN executable and its models. See Modules."
        case "Crop image":return "Choose an image and drag to crop. The result is saved as a new PNG."
        case "Compress images":return "Export JPEG copies. Compare the original and compressed images in Queue."
        case "Resize images":return "Fit the longest side to a pixel limit while preserving proportions. Outputs PNG."
        case "Strip metadata":return "Rebuild images from pixels as PNG files without the original EXIF or GPS tags."
        case "Extract subtitles":return "Save the first text subtitle track as an SRT file."
        case "Embed subtitles":return "Add a selectable text subtitle track to a new MKV file."
        case "Replace audio":return "Keep the original video and fit the new audio to its duration in an MKV file."
        case "Edit tags":return "Create MP3 copies. Empty fields retain existing tags."
        case "Color palette":return "Get up to eight dominant colors. Click a swatch in Queue to copy its hex code."
        case "PDF to images":return "Export each page as a PNG in a new folder."
        case "Split clips":return "Export consecutive MP4 clips into a new folder."
        case "Extract frame":return "Save a single frame at the selected time as a PNG."
        case "Remove background","Replace background":return "Apple Vision isolates the foreground on this Mac. Output is PNG."
        default:return "Add files in playback or page order. Use the arrows to rearrange them."
        }
    }
    var types:[UTType] {
        if tool=="PDF to images" { return [.pdf] }
        if page == .images || ["AI upscale","Remove background","Replace background"].contains(tool) { return [.image] }
        return [.data]
    }
    func add(_ urls:[URL]) {
        if let issue = MediaInput.issue(urls) { error = issue; return }
        if tool == "Crop image" {
            guard urls.count == 1 else { error = "Drop one image to crop."; return }
            inputs = urls
            crop = CropCanvas.full
        } else { inputs += urls }
        error = ""
    }
    func pick(_ secondary:Bool = false) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = !secondary && tool != "Crop image"
        panel.allowedContentTypes = secondary ? [.data] : types
        if panel.runModal() == .OK {
            if secondary {
                if let issue = MediaInput.issue(panel.urls) { error = issue; return }
                extra = panel.url
                error = ""
            } else { add(panel.urls) }
        }
    }
    var body:some View {
        Text(page.rawValue).font(.system(size:28,weight:.bold))
        LazyVGrid(columns:[GridItem(.adaptive(minimum:155))],spacing:9) {
            ForEach(tools,id:\.self) { option in
                Button {
                    if tool != option {
                        drafts[tool] = (inputs,extra)
                        inputs = drafts[option]?.0 ?? []
                        extra = drafts[option]?.1
                        error = ""
                        selected = option
                    }
                } label: {
                    Text(option).fontWeight(.medium).frame(maxWidth:.infinity).frame(height:40)
                        .foregroundStyle(tool==option ? Color.white : ink)
                        .background(tool==option ? accent : paper,in:RoundedRectangle(cornerRadius:10))
                }
            }
        }
        VStack(alignment:.leading,spacing:15) {
            Text(hint).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            Button { pick() } label:{
                Label(tool == "Crop image" ? "Drop an image here or choose one" : "Drop files here or choose files",systemImage:"plus.circle").fontWeight(.medium)
                    .frame(maxWidth:.infinity).frame(height:90).foregroundStyle(purple).background(lilac,in:RoundedRectangle(cornerRadius:12))
            }.fileDrop(active:enabled,hovering:$hovering) { urls in add(urls) }
            fileList
            if tool=="Crop image", let url = inputs.first { CropCanvas(url:url,crop:$crop) }
            options
        }.panel()
        HStack {
            Image(systemName:"folder")
            Text(URL(fileURLWithPath:folder).lastPathComponent).help(folder)
            Button("Change") { if let path = chooseDirectory() { folder = path } }.foregroundStyle(purple)
            Spacer()
            Button(action:submit) {
                Label("Add to queue",systemImage:"plus").fontWeight(.semibold).padding(.horizontal,24).frame(height:44).foregroundStyle(.white).background(accent,in:RoundedRectangle(cornerRadius:10))
            }
        }
        if !error.isEmpty { Text(error).foregroundStyle(.red) }
    }
    @ViewBuilder var fileList:some View {
        if !inputs.isEmpty {
            HStack {
                Text("\(inputs.count) selected").fontWeight(.semibold)
                Spacer()
                Button("Clear") { inputs = [] }.foregroundStyle(purple)
            }
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(inputs.indices,id:\.self) { i in
                        HStack {
                            Text(inputs[i].lastPathComponent).lineLimit(1)
                            Spacer()
                            if combine {
                                Button { inputs.swapAt(i,i-1) } label:{Image(systemName:"chevron.up")}.disabled(i==0)
                                Button { inputs.swapAt(i,i+1) } label:{Image(systemName:"chevron.down")}.disabled(i+1==inputs.count)
                            }
                            Button { inputs.remove(at:i) } label:{ Image(systemName:"xmark.circle") }
                        }.padding(.horizontal,6).frame(height:26)
                    }
                }
            }.frame(height:min(160,CGFloat(inputs.count)*34))
        }
    }
    @ViewBuilder var options:some View {
        if let extraTitle {
            Button { pick(true) } label:{ Label(extra?.lastPathComponent ?? extraTitle,systemImage:"paperclip").foregroundStyle(purple) }
            if extra != nil { Button("Remove attachment") { extra = nil }.foregroundStyle(muted) }
        }
        if tool=="Edit tags" {
            HStack { TextField("Title",text:$title); TextField("Artist",text:$artist); TextField("Album",text:$album) }
        }
        if tool=="Split clips" { TextField("Seconds per clip",text:$interval).fieldWithTitle("Seconds per clip") }
        if tool=="Extract frame" { TextField("Time",text:$time).fieldWithTitle("Time · seconds or hh:mm:ss") }
        if tool=="Resize images" { TextField("Pixels",text:$pixels).fieldWithTitle("Longest side in pixels") }
        if tool=="Compress images" {
            HStack(spacing:12) {
                Text("JPEG quality")
                Slider(value:$quality,in:10...100,step:10).frame(maxWidth:240)
                Text("\(Int(quality))%").monospacedDigit().frame(width:44)
                Stepper("Fine adjustment",value:$quality,in:5...100,step:1).labelsHidden().help("Adjust by 1%")
            }
        }
    }
    func submit() {
        guard !inputs.isEmpty else { error = "Choose at least one source file."; return }
        if let issue = MediaInput.issue(inputs + (extra.map { [$0] } ?? [])) { error = issue; return }
        if combine && inputs.count<2 && tool != "Images to PDF" { error = "Choose at least two files."; return }
        if extraTitle != nil && extra == nil && tool != "Edit tags" { error = "Choose the second file."; return }
        if tool=="Split clips" && !(Double(interval).map{$0.isFinite && $0>0} ?? false) { error = "Enter a positive interval."; return }
        if tool=="Extract frame" && parseTime(time)==nil { error = "Check the frame time."; return }
        if tool=="Resize images" && !(1...16384).contains(Int(pixels) ?? 0) { error = "Enter 1–16384 pixels."; return }
        let groups = combine ? [inputs] : inputs.map{[$0]}
        let requests:[Recipe] = groups.map { files in
            var recipe:Recipe = ["action":tool=="Remove background" ? "remove":"studio","tool":tool,"source":files[0].path,"folder":folder,"mode":"image","format":"png"]
            recipe["files"] = (try? JSONEncoder().encode(files.map(\.path))).map{String(decoding:$0,as:UTF8.self)}
            recipe["extra"] = extra?.path
            recipe["title"] = title
            recipe["artist"] = artist
            recipe["album"] = album
            recipe["interval"] = interval
            recipe["time"] = String(parseTime(time) ?? 0)
            recipe["pixels"] = pixels
            if tool=="Crop image" { recipe["cropRect"] = CropCanvas.encode(crop) }
            recipe["quality"] = String(Int(quality))
            return recipe
        }
        queue.enqueue(requests)

    }
}
extension View {
    func fieldWithTitle(_ label:String)->some View {
        HStack { Text(label); Spacer(); self.frame(width:135).textFieldStyle(.roundedBorder) }
    }
}
