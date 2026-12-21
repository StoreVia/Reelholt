import SwiftUI
import UniformTypeIdentifiers

@main struct WorkspaceSmoke {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named:.darkAqua)
        func settle(_ seconds:Double) { RunLoop.main.run(until:Date().addingTimeInterval(seconds)) }
        let base = URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent()
        let bundle = base.appendingPathComponent("Reelholt.app")
        try FileManager.default.createDirectory(at:bundle,withIntermediateDirectories:false)
        let alias = base.appendingPathComponent("clip.mp4")
        try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:bundle)
        let source = base.appendingPathComponent("a clip.mp4")
        let second = base.appendingPathComponent("second.mp4")
        try Data([1]).write(to:source)
        try Data([2]).write(to:second)
        precondition(MediaInput.issue([source]) == nil)
        for bad in [bundle,alias,base,base.appendingPathComponent("missing.mp4")] {
            precondition(MediaInput.issue([source,bad]) != nil)
        }
        let editor = WorkspaceEngines.all[.edit]!
        WorkspacePage(engine:editor,page:.edit,visible:true).selectFiles([bundle])
        precondition(editor.failed && !editor.busy && !editor.message.contains(bundle.path))
        var dropped:[URL]?
        let providers = [source,second].map { NSItemProvider(item:$0.dataRepresentation as NSData,typeIdentifier:UTType.fileURL.identifier) }
        MediaInput.load(providers) { dropped = $0 }
        let deadline = Date().addingTimeInterval(4)
        while dropped == nil && Date()<deadline { settle(0.02) }
        precondition(dropped == [source,second])
        print("Drop order, app bundle, symlink, missing file and folder checks passed")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1024,height:740),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        let size = NSSize(width:1024,height:740)
        let hit = WindowCloseGuard.Attachment.titleBarHit
        precondition(hit(NSPoint(x:150,y:728),2,size))
        precondition(!hit(NSPoint(x:14,y:728),2,size))
        precondition(!hit(NSPoint(x:150,y:640),2,size))
        precondition(!hit(NSPoint(x:150,y:728),1,size))
        print("Title bar hit testing and excluded controls passed")
        if NSScreen.main != nil {
            let zoomWindow = NSWindow(contentRect:NSRect(x:60,y:60,width:560,height:380),styleMask:[.titled,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
            zoomWindow.orderBack(nil)
            settle(0.15)
            let originalFrame = zoomWindow.frame
            func doubleClick(_ x:CGFloat,_ offset:CGFloat) -> Bool {
                let point = NSPoint(x:x,y:zoomWindow.frame.height-offset)
                return WindowCloseGuard.Attachment.handleZoom(at:point,clicks:2,in:zoomWindow)
            }
            precondition(!doubleClick(14,12) && !doubleClick(150,100))
            precondition(doubleClick(150,12))
            settle(0.45)
            precondition(zoomWindow.frame.width > originalFrame.width)
            precondition(doubleClick(150,12))
            settle(0.45)
            precondition(zoomWindow.frame.size == originalFrame.size)
            zoomWindow.orderOut(nil)
            print("Title bar zoom, restore and excluded controls passed")
        }
        let track = TrimSurface.Track(frame:NSRect(x:0,y:0,width:424,height:62))
        let container = NSView(frame:window.contentView!.bounds)
        window.contentView = container
        container.addSubview(track)
        var selected = -1, time = 0.0
        track.change = { selected = $0; time = $1 }
        func drag(_ from:Double,_ to:Double) {
            func event(_ type:NSEvent.EventType,_ x:Double)->NSEvent {
                NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:30),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            track.mouseDown(with:event(.leftMouseDown,from))
            track.mouseDragged(with:event(.leftMouseDragged,to))
            track.mouseUp(with:event(.leftMouseUp,to))
        }
        drag(5,105)
        precondition(selected == 0 && abs(time-0.25)<0.001)
        drag(419,319)
        precondition(selected == 1 && abs(time-0.75)<0.001)
        drag(215,312)
        precondition(selected == 2 && abs(time-0.75)<0.001)
        print("Start handle, end handle and scrub checks passed")
        var start = "", end = ""
        let strip = Filmstrip(visible:true,data:Timeline(duration:100,frames:[""],source:"/tmp/reelholt-test-no-audio"),
            exportProgress:nil,start:Binding(get:{start},set:{start=$0}),end:Binding(get:{end},set:{end=$0}),ringtone:false)
        let timeline = NSHostingView(rootView:strip.frame(width:700,height:260))
        window.contentView = timeline
        window.orderBack(nil)
        settle(0.45)
        func findTrack(_ view:NSView)->TrimSurface.Track? {
            if let match = view as? TrimSurface.Track { return match }
            for sub in view.subviews { if let found = findTrack(sub) { return found } }
            return nil
        }
        let surface = findTrack(timeline)!
        precondition(surface.bounds.width >= 690 && surface.bounds.height >= 60,"Unexpected hit area "+NSStringFromRect(surface.bounds))
        func moveHandle(_ x:Double,_ delta:Double) {
            func makeEvent(_ type:NSEvent.EventType,_ offset:Double)->NSEvent {
                let point = surface.convert(NSPoint(x:x+offset,y:30),to:nil)
                return NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            window.sendEvent(makeEvent(.leftMouseDown,0))
            window.sendEvent(makeEvent(.leftMouseDragged,delta))
            window.sendEvent(makeEvent(.leftMouseUp,delta))
            settle(0.2)
        }
        moveHandle(10,surface.span/4)
        moveHandle(surface.bounds.width-10,-surface.span/4)
        print("Selected range",start,end)
        precondition(parseTime(start)==25 && parseTime(end)==75)
        let queue = WorkList.shared
        RuntimeSetup.shared.refresh()
        let service = WorkspaceEngines.all[.download]!
        if let icon = NSImage(contentsOfFile:"Assets/Reelholt.png") { app.applicationIconImage = icon }
        let view = NSHostingView(rootView:Content(engine:Engine()).preferredColorScheme(.dark).frame(width:1024,height:740))
        window.contentView = view
        window.orderBack(nil)
        settle(0.6)
        precondition(window.standardWindowButton(.closeButton)?.action == #selector(NSApplication.terminate(_:)))
        let meta = try JSONDecoder().decode(Metadata.self,from:Data("""
        {"title":"Test clip","thumbnail":"","creator":"Local sample","video":true,"audio":true,"duration":30,"sourceVideo":"WEBM","qualities":[{"id":"2160","label":"2160p","containers":"WEBM"}],"tracks":[]}
        """.utf8))
        let job = Export(["label":"Test clip","format":"original","action":"download"])
        job.state = .running
        job.status = "Downloading"
        job.progress = 0.42
        func snapshot(_ name:String) throws {
            guard let folder = ProcessInfo.processInfo.environment["PREVIEW_DIR"] else { return }
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:folder+"/"+name+".png"))
        }
        try snapshot("reelholt")
        if let folder = ProcessInfo.processInfo.environment["PREVIEW_DIR"] {
            let strip = NSHostingView(rootView:PlatformStrip().frame(width:850).padding(14).background(bg).preferredColorScheme(.dark))
            let preview = NSWindow(contentRect:NSRect(x:0,y:0,width:878,height:72),styleMask:.borderless,backing:.buffered,defer:false)
            preview.contentView = strip
            preview.setContentSize(NSSize(width:878,height:72))
            preview.orderBack(nil)
            settle(0.3)
            let rep = strip.bitmapImageRepForCachingDisplay(in:strip.bounds)!
            strip.cacheDisplay(in:strip.bounds,to:rep)
            preview.orderOut(nil)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:folder+"/platforms.png"))
        }
        service.metadata = meta
        settle(0.65)
        try snapshot("before-activity")
        queue.jobs = [job]
        settle(0.65)
        try snapshot("download")
        queue.jump = .images
        settle(0.85)
        try snapshot("images")
        queue.jump = .download
        settle(0.85)
        precondition(service.metadata?.title == "Test clip")
        try snapshot("returned")
        queue.jump = .queue
        settle(0.75)
        try snapshot("queue-overlay")
        let tracks = (1...38).map { index in
            Export(["playlistID":"sample","playlistTitle":"Evening mix","label":"Track " + String(index)])
        }
        for track in tracks.prefix(30) { track.didSave("/tmp/" + track.name + ".mp3") }
        tracks[30].state = .running
        tracks[30].progress = 0.4
        queue.jobs = tracks
        settle(0.5)
        try snapshot("playlist-running")
        func press(_ label:String) {
            NotificationCenter.default.post(name:Notification.Name("TestScrollShortcut"),object:label)
            settle(0.6)
        }
        press("Go to current download")
        try snapshot("playlist-current")
        press("Scroll to bottom")
        try snapshot("playlist-bottom")
        press("Scroll to top")
        try snapshot("playlist-top")
        queue.jump = .images
        settle(0.6)
        queue.jump = .queue
        settle(0.8)
        try snapshot("playlist-return")
        for track in tracks { track.didSave("/tmp/" + track.name + ".mp3") }
        queue.objectWillChange.send()
        settle(0.5)
        try snapshot("playlist-saved")
        queue.jobs = []
        queue.jump = .download
        service.metadata = nil
        service.playlist = try JSONDecoder().decode(Playlist.self,from:Data("""
        {"title":"Test album","site":"Spotify","note":"","tracks":[{"position":1,"title":"Track one","artist":"Local sample","duration":120}]}
        """.utf8))
        settle(0.75)
        try snapshot("playlist-quality")
        precondition(WorkspaceEngines.all[.convert] !== service)
        print("Window close interception and workspace isolation checks passed")
    }
}
