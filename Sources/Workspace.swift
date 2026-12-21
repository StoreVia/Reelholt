import SwiftUI
import UniformTypeIdentifiers

enum WorkspaceEngines {
    static let all = Dictionary(uniqueKeysWithValues:Page.allCases.map { ($0,Engine()) })
    static var busy:Bool { all.values.contains { $0.busy } }
    static func shutdown(_ done:@escaping () -> Void) {
        var remaining = all.count - 1
        for (key,engine) in all where key != .history {
            engine.shutdown {
                remaining -= 1
                if remaining == 0 { done() }
            }
        }
    }
}

struct WindowCloseGuard:NSViewRepresentable {
    final class Attachment:NSView {
        private var monitor:Any?
        static func titleBarHit(_ point:NSPoint,clicks:Int,size:NSSize) -> Bool {
            clicks == 2 && point.y >= size.height - 24 && point.y <= size.height &&
                point.x > 82 && point.x < size.width - 12
        }
        static func handleZoom(at point:NSPoint,clicks:Int,in window:NSWindow) -> Bool {
            guard titleBarHit(point,clicks:clicks,size:window.frame.size),
                  window.styleMask.contains(.resizable), !window.styleMask.contains(.fullScreen),
                  window.attachedSheet == nil else { return false }
            window.zoom(nil)
            return true
        }
        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            super.viewDidMoveToWindow()
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown]) { [weak window] event in
                if event.type == .leftMouseDown {
                    guard let window,event.window === window else { return event }
                    return Attachment.handleZoom(at:event.locationInWindow,clicks:event.clickCount,in:window) ? nil : event
                }
                guard let window,window.isKeyWindow,event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "w" else { return event }
                NSApp.terminate(nil)
                return nil
            }
            let button = window.standardWindowButton(.closeButton)
            button?.target = NSApp
            button?.action = #selector(NSApplication.terminate(_:))
        }
    }
    func makeNSView(context:Context) -> Attachment { Attachment() }
    func updateNSView(_ view:Attachment,context:Context) {}
}

struct ActivityStack:View {
    @ObservedObject var queue:WorkList
    let page:Page
    let navigate:(Page)->Void
    @State private var collapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var jobs:[Export] {
        let live = queue.active
        let incoming = live.filter { $0.state != .pending } + live.filter { $0.state == .pending }
        let finished = queue.recent.compactMap { id in queue.jobs.first { $0.id == id && !$0.active } }
        return incoming + finished
    }
    var body:some View {
        let entries = jobs
        VStack(alignment:.trailing,spacing:5) {
            ForEach(Page.allCases,id:\.self) { key in
                ServiceStatus(engine:WorkspaceEngines.all[key]!,screen:key,current:page,navigate:navigate)
            }
            if !entries.isEmpty {
                HStack(spacing:9) {
                    Button { navigate(.queue) } label:{
                        Label("Queue · "+String(queue.active.count)+" active",systemImage:"list.bullet.rectangle")
                    }.foregroundStyle(purple)
                    Button { collapsed.toggle() } label:{
                        Image(systemName:collapsed ? "chevron.down":"chevron.up").frame(width:22,height:20)
                    }.help(collapsed ? "Show activity" : "Collapse activity")
                }.font(.callout).padding(.horizontal,10).padding(.vertical,3).background(paper,in:Capsule())
                if !collapsed {
                    ForEach(entries.prefix(3)) { job in
                        Button { navigate(.queue) } label:{ CompactJob(job:job) }
                            .transition(reduced ? .identity : .move(edge:.trailing).combined(with:.opacity))
                    }
                }
            } else if page != .queue && queue.jobs.contains(where:{$0.state == .recovered}) {
                Button("Review interrupted jobs in Queue") { navigate(.queue) }.foregroundStyle(purple)
            }
        }.frame(maxWidth:390,alignment:.trailing).padding(.trailing,16).padding(.top,8)
            .animation(reduced ? nil : .snappy(duration:0.26),value:entries.prefix(3).map(\.id))
            .animation(reduced ? nil : .snappy(duration:0.22),value:collapsed)
            .onChange(of:page,initial:true) { old,new in
                if new == .queue { collapsed = true }
                else if old == .queue { collapsed = false }
            }
            .onChange(of:queue.active.isEmpty) { _,empty in if !empty { collapsed = page == .queue } }
    }
}

struct CompactJob:View {
    @ObservedObject var job:Export
    var body:some View {
        HStack(spacing:10) {
            JobArtwork(job:job,compact:true)
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(job.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let value = job.displayedProgress,job.active {
                        Text(value,format:.percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(purple)
                    } else { Text(job.state.rawValue).foregroundStyle(job.state == .failed ? .red : purple) }
                }
                if job.active {
                    TransferBar(value:job.displayedProgress,running:job.state == .running)
                    Text(job.state == .running ? job.status : job.state.rawValue).font(.caption).foregroundStyle(muted).lineLimit(1)
                } else { Text(job.status).foregroundStyle(muted).lineLimit(1) }
            }
        }.font(.callout).panel(10).contentShape(Rectangle()).help(job.status)
    }
}
struct ServiceStatus:View {
    @ObservedObject var engine:Engine
    let screen:Page
    let current:Page
    let navigate:(Page)->Void
    var body:some View {
        if engine.busy || (!engine.message.isEmpty && (screen == current || screen == .history)) {
            VStack(spacing:6) {
                HStack {
                    Button { navigate(screen) } label:{
                        Image(systemName:screen.icon).foregroundStyle(purple)
                        Text(engine.message.isEmpty ? screen.rawValue : engine.message).lineLimit(2)
                    }.help(engine.message)
                    Spacer()
                    if engine.listingBusy { Button("Stop") { engine.stopListing() }.foregroundStyle(purple) }
                    if !engine.busy { Button { engine.message = "" } label:{ Image(systemName:"xmark.circle.fill") } }
                }
                if engine.busy { TransferBar(value:engine.progress,running:true) }
            }.font(.callout).panel(11)
        }
    }
}

enum MediaInput {
    static func issue(_ urls:[URL]) -> String? {
        guard !urls.isEmpty else { return "Choose a local media file." }
        for url in urls {
            guard url.isFileURL, let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys:[.isRegularFileKey,.isReadableKey,.isDirectoryKey,.isPackageKey]) else {
                return "This file is unavailable. Choose it again."
            }
            if values.isDirectory == true || values.isPackage == true {
                return "Choose a media file instead of an app or folder."
            }
            guard values.isRegularFile == true, values.isReadable == true else {
                return "Reelholt can’t read this file. Choose another file."
            }
        }
        return nil
    }

    static func load(_ providers:[NSItemProvider],completion:@escaping ([URL])->Void) {
        let group = DispatchGroup()
        var urls = Array<URL?>(repeating:nil,count:providers.count)
        for (index,item) in providers.enumerated() {
            group.enter()
            item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { data,_ in
                DispatchQueue.main.async {
                    urls[index] = data.flatMap { URL(dataRepresentation:$0,relativeTo:nil) }
                    group.leave()
                }
            }
        }
        group.notify(queue:.main) {
            let batch = urls.compactMap { $0 }
            completion(batch.count == providers.count ? batch : [])
        }
    }
}

struct FileDrop:ViewModifier {
    let active:Bool
    @Binding var hovering:Bool
    let receive:([URL])->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content:FileDrop.Content)->some View {
        content.overlay {
            if hovering && active {
                RoundedRectangle(cornerRadius:15).fill(lilac)
                    .overlay(RoundedRectangle(cornerRadius:15).stroke(purple.gradient,lineWidth:2))
                    .overlay {
                        Label("Release to add files",systemImage:"arrow.down.to.line.compact")
                            .font(.headline).foregroundStyle(purple)
                            .symbolEffect(.bounce,options:.repeating,isActive:!reduced)
                    }.allowsHitTesting(false)
            }
        }.scaleEffect(hovering && active && !reduced ? 1.015 : 1)
            .animation(reduced ? nil : .spring(duration:0.22),value:hovering)
            .onDrop(of:[UTType.fileURL],isTargeted:$hovering) { providers in
                guard active,!providers.isEmpty else { return false }
                MediaInput.load(providers) { urls in receive(urls) }
                return true
            }
    }
}
extension View {
    func fileDrop(active:Bool,hovering:Binding<Bool>,receive:@escaping ([URL])->Void)->some View {
        modifier(FileDrop(active:active,hovering:hovering,receive:receive))
    }
}

struct CropCanvas:View {
    let url:URL
    @Binding var crop:CGRect
    @State private var preview:CGImage?
    @State private var pixels = CGSize.zero
    @State private var failure = false
    @State private var initial:CGRect?
    @State private var handle = -1
    static let full = CGRect(x:0,y:0,width:1,height:1)
    static func encode(_ rect:CGRect)->String {
        [rect.minX,rect.minY,rect.width,rect.height].map { String(Double($0)) }.joined(separator:",")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("Crop",systemImage:"crop").font(.headline)
                Spacer()
                if pixels.width > 0 {
                    Text("\(Int(pixels.width)) × \(Int(pixels.height)) → \(Int((pixels.width*crop.width).rounded())) × \(Int((pixels.height*crop.height).rounded())) px")
                        .font(.callout).monospacedDigit().foregroundStyle(muted)
                }
                Button("Reset") { crop = Self.full }.foregroundStyle(purple)
            }
            if let preview {
                GeometryReader { geo in
                    let scale = min((geo.size.width-24)/CGFloat(preview.width),(geo.size.height-24)/CGFloat(preview.height))
                    let size = CGSize(width:CGFloat(preview.width)*scale,height:CGFloat(preview.height)*scale)
                    let r = crop.applying(CGAffineTransform(scaleX:size.width,y:size.height))
                    ZStack(alignment:.topLeading) {
                        Image(decorative:preview,scale:1).resizable().frame(width:size.width,height:size.height)
                        Path { p in p.addRect(CGRect(origin:.zero,size:size)); p.addRect(r) }
                            .fill(.black.opacity(0.57),style:FillStyle(eoFill:true))
                        Rectangle().strokeBorder(.white,lineWidth:1.5).frame(width:r.width,height:r.height).offset(x:r.minX,y:r.minY)
                        ForEach(1...2,id:\.self) { n in
                            Color.white.opacity(0.42).frame(width:1,height:r.height).offset(x:r.minX+r.width*CGFloat(n)/3,y:r.minY)
                            Color.white.opacity(0.42).frame(width:r.width,height:1).offset(x:r.minX,y:r.minY+r.height*CGFloat(n)/3)
                        }
                        ForEach(0..<4,id:\.self) { n in
                            Circle().fill(.white).frame(width:13,height:13).shadow(radius:2)
                                .position(x:n%2==0 ? r.minX : r.maxX,y:n<2 ? r.minY:r.maxY)
                        }
                    }.frame(width:size.width,height:size.height)
                        .padding(10).contentShape(Rectangle())
                        .highPriorityGesture(drag(size))
                        .position(x:geo.size.width/2,y:geo.size.height/2)
                }.frame(height:302).background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:12))
                Text("Drag a corner to resize, drag inside to move, or draw outside to start again.").font(.caption).foregroundStyle(muted)
            } else if failure { Text("Unable to preview this image.").foregroundStyle(.orange) }
            else { ProgressView().frame(maxWidth:.infinity) }
        }.task(id:url) {
            preview = nil
            failure = false
            let result = await Task.detached(priority:.userInitiated) { () -> (CGImage,CGSize)? in
                guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
                      let w = props[kCGImagePropertyPixelWidth] as? Int,let h = props[kCGImagePropertyPixelHeight] as? Int,
                      let img = CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600] as CFDictionary) else { return nil }
                let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
                return (img,CGSize(width:rotated ? h:w,height:rotated ? w:h))
            }.value
            guard !Task.isCancelled else { return }
            if let result { preview = result.0; pixels = result.1 } else { failure = true }
        }
    }
    func drag(_ size:CGSize)->some Gesture {
        DragGesture(minimumDistance:1).onChanged { value in
            let x = (value.startLocation.x-10)/size.width, y = (value.startLocation.y-10)/size.height
            let dx = value.translation.width/size.width,dy = value.translation.height/size.height
            if initial == nil {
                initial = crop
                let right = x > crop.midX, bottom = y > crop.midY
                if abs(x-(right ? crop.maxX:crop.minX))*size.width<18 && abs(y-(bottom ? crop.maxY:crop.minY))*size.height<18 {
                    handle = (right ? 1:0)+(bottom ? 2:0)
                } else { handle = crop.contains(CGPoint(x:x,y:y)) && crop != Self.full ? 4 : 5 }
            }
            guard let old = initial else { return }
            let mx = min(0.1,12/size.width),my = min(0.1,12/size.height)
            if handle == 4 {
                crop.origin = CGPoint(x:max(0,min(1-old.width,old.minX+dx)),y:max(0,min(1-old.height,old.minY+dy)))
            } else if handle == 5 {
                let a = max(0,min(1,x)),b = max(0,min(1,y))
                let c = max(0,min(1,x+dx)),d = max(0,min(1,y+dy))
                if abs(c-a)>=mx && abs(d-b)>=my { crop = CGRect(x:min(a,c),y:min(b,d),width:abs(c-a),height:abs(d-b)) }
            } else {
                let left = handle%2 == 0 ? max(0,min(old.maxX-mx,old.minX+dx)) : old.minX
                let right = handle%2 == 1 ? min(1,max(old.minX+mx,old.maxX+dx)) : old.maxX
                let top = handle<2 ? max(0,min(old.maxY-my,old.minY+dy)) : old.minY
                let bottom = handle>=2 ? min(1,max(old.minY+my,old.maxY+dy)) : old.maxY
                crop = CGRect(x:left,y:top,width:right-left,height:bottom-top)
            }
        }.onEnded { _ in initial = nil }
    }
}
