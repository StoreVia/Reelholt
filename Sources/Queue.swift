import SwiftUI
import QuickLook
import UserNotifications
import CryptoKit

typealias Recipe = [String:String]
let prefs = UserDefaults.standard
func bytes(_ value:Int64)->String { ByteCountFormatter.string(fromByteCount:value,countStyle:.file) }
func fileBytes(_ url:URL)->Int64 {
    (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize).map(Int64.init) ?? 0
}
final class Export:ObservableObject,Identifiable {
    let id = UUID()
    enum State:String { case pending = "Waiting", running = "Running", paused = "Paused", stopping = "Stopping", cancelled = "Cancelled", failed = "Failed", saved = "Saved", recovered = "Interrupted" }
    @Published var state = State.pending
    var recipe:Recipe
    var worker:Engine?
    @Published var progress:Double?
    var rendering = false
    @Published var status = ""
    var path = ""
    @Published var log = [String]()
    var startedAt = Date()
    var name:String { recipe["label"] ?? URL(fileURLWithPath:recipe["source"] ?? "").lastPathComponent }
    var operation:String {
        if recipe["format"] == "original" {
            return path.isEmpty ? "Original" : URL(fileURLWithPath:path).pathExtension.uppercased()
        }
        return recipe["tool"] ?? (recipe["format"] ?? "").uppercased()
    }
    var active:Bool { state == .running || state == .stopping || state == .pending || state == .paused }
    func didSave(_ file:String) {
        path = file
        status = URL(fileURLWithPath:file).lastPathComponent
        rendering = false
        progress = 1
        state = .saved
    }
    var displayedProgress:Double? {
        switch state {
        case .saved: return 1
        case .running,.paused: return progress.map { min(0.99,$0) }
        default: return nil
        }
    }
    var key:String {
        let data = recipe.filter { !["artwork","manifest","estimate","downloadBytes","label","threads","hardware","playlistID","playlistTitle"].contains($0.key) }
        let json = try? JSONSerialization.data(withJSONObject:data,options:.sortedKeys)
        return Data(SHA256.hash(data:json ?? Data())).base64EncodedString()
    }
    init(_ values:Recipe) { recipe = values }
}

final class WorkList:ObservableObject {
    static let shared = WorkList()
    @Published var jobs = [Export]()
    @Published var incoming = [URL]()
    @Published var jump:Page?
    @Published var recent:[UUID] = []
    weak var owner:Engine?
    var closing = false
    private var activity:NSObjectProtocol?
    private var onDrained:(()->Void)?
    private var savedKeys = prefs.dictionary(forKey:"completedRecipes") as? Recipe ?? [:]
    var active:[Export] { jobs.filter(\.active) }
    var first:Export? { jobs.first { $0.state == .running } ?? active.first }
    var limit:Int { max(1,min(4,prefs.integer(forKey:"parallel"))) }

    init() {
        if prefs.bool(forKey:"recover"),let saved = prefs.array(forKey:"interrupted") as? [Recipe] {
            jobs = saved.map { let item = Export($0); item.state = .recovered; return item }
        }
    }
    func persist() {
        if !closing && prefs.bool(forKey:"recover") {
            let recipes = jobs.filter{($0.active || $0.state == .recovered) && $0.state != .stopping && $0.path.isEmpty}
                .map { $0.recipe.filter{$0.key != "manifest" && $0.key != "artwork"} }
            prefs.set(recipes,forKey:"interrupted")
        } else { prefs.removeObject(forKey:"interrupted") }
    }
    private var historyInfo = prefs.dictionary(forKey:"playlistHistory") as? [String:Recipe] ?? [:]
    func historyRows(_ paths:[String]) -> [MediaRow<String>] {
        let rows = MediaRow.group(paths,metadata:{ historyInfo[$0] ?? [:] },identity:{ $0 })
        return rows.map { row in
            guard row.title != nil else { return row }
            var result = row
            result.items.sort { (historyInfo[$0]?["number"] ?? "") < (historyInfo[$1]?["number"] ?? "") }
            return result
        }
    }
    var rows:[MediaRow<Export>] {
        MediaRow.group(jobs,metadata:{ $0.recipe },identity:{ $0.id.uuidString })
    }
    func clearHistory() {
        historyInfo = [:]
        prefs.removeObject(forKey:"playlistHistory")
        owner?.history = []
        savedKeys = [:]
        prefs.removeObject(forKey:"completedRecipes")
    }
    func enqueue(_ requests:[Recipe],playlistTitle:String? = nil) {
        let batchID = UUID().uuidString
        guard !closing else { return }
        var seen = Set(active.map(\.key))
        var added = [Export]()
        var skipped = 0
        for request in requests {
            let job = Export(request)
            if prefs.bool(forKey:"duplicates"),request["action"]=="download",
               (!seen.insert(job.key).inserted || savedKeys[job.key].map { FileManager.default.fileExists(atPath:$0) } == true) {
                skipped += 1
                continue
            }
            if let playlistTitle {
                job.recipe["playlistID"] = batchID
                job.recipe["playlistTitle"] = playlistTitle.isEmpty ? "Playlist" : playlistTitle
            }
            added.append(job)
        }
        jobs.append(contentsOf:added)
        if skipped>0 {
            owner?.message = "Skipped \(skipped) duplicate download(s). You can allow duplicates in Settings."
            owner?.failed = true
        }
        pump()
    }
    func pump() {
        guard !closing else { return }
        while jobs.filter({$0.worker != nil}).count < limit,let job = jobs.first(where:{$0.state == .pending}) {
            let worker = Engine()
            job.worker = worker
            job.startedAt = Date()
            job.state = .running
            job.status = "Starting…"
            worker.observer = { [weak self,weak job,weak worker] event in
                guard let self,let job,let worker,job.worker === worker else { return }
                if let row = event.log {
                    job.log = Array((job.log+[row]).suffix(180))
                }
                if let path = event.path {
                    job.didSave(path)
                    if let owner = self.owner {
                        let paths = Array(([path]+owner.history.filter{$0 != path}).prefix(100))
                        let retained = Set(paths)
                        self.historyInfo = self.historyInfo.filter { retained.contains($0.key) }
                        self.historyInfo[path] = job.recipe["playlistID"] == nil ? nil :
                            job.recipe.filter { ["playlistID","playlistTitle","number"].contains($0.key) }
                        prefs.set(self.historyInfo,forKey:"playlistHistory")
                        owner.history = paths
                        if job.recipe["action"]=="download" {
                            self.savedKeys[job.key] = path
                            self.savedKeys = self.savedKeys.filter{owner.history.contains($0.value)}
                            prefs.set(self.savedKeys,forKey:"completedRecipes")
                        }
                    }
                    self.persist()
                }
                if event.log == nil {
                    if job.path.isEmpty {
                        job.progress = worker.progress
                        job.rendering = worker.rendering
                        job.status = worker.message
                    }
                    if job.recipe["playlistID"] == nil || event.path != nil || event.done == true {
                        self.objectWillChange.send()
                    }
                }
                if event.done == true {
                    worker.shutdown { [weak self,weak job] in
                        if let job { self?.finish(job) }
                    }
                }
            }
            var request = job.recipe
            request["artwork"] = nil
            request["playlistID"] = nil
            request["playlistTitle"] = nil
            request["hardware"] = prefs.bool(forKey:"hardware") ? "yes":"no"
            request["threads"] = String(max(1,prefs.integer(forKey:"threads")))
            worker.run(request)
            if !worker.busy { job.status = worker.message; job.worker = nil; job.state = .failed }
        }
        let awake = prefs.bool(forKey:"awake") && jobs.contains{$0.state == .running}
        if awake && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options:[.idleSystemSleepDisabled,.userInitiated],reason:"Reelholt is exporting media")
        } else if !awake,let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        persist()
        objectWillChange.send()
    }
    private func finish(_ job:Export) {
        guard job.worker != nil else { return }
        job.worker = nil
        job.recipe["manifest"] = nil
        if !job.path.isEmpty {
            if prefs.bool(forKey:"notifications") {
                let content = UNMutableNotificationContent()
                content.title = "Reelholt export complete"
                content.body = URL(fileURLWithPath:job.path).lastPathComponent
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:job.id.uuidString,content:content,trigger:nil))
            }
        } else if job.state == .stopping {
            job.state = .cancelled
            job.status = ""
        } else { job.state = .failed }
        if !closing {
            recent = [job.id] + recent.filter { $0 != job.id }.prefix(2)
            DispatchQueue.main.asyncAfter(deadline:.now()+5) { [weak self,id=job.id] in
                self?.recent.removeAll { $0 == id }
            }
        }
        if closing {
            if jobs.allSatisfy({$0.worker == nil}) { onDrained?(); onDrained = nil }
        } else { pump() }
    }
    func control(_ job:Export,_ command:String) {
        guard !closing else { return }
        switch command {
        case "pause":
            job.state = .paused
            job.worker?.control("pause")
        case "resume":
            job.state = job.worker == nil ? .pending : .running
            job.worker?.control("resume")
        case "cancel":
            job.state = job.worker == nil ? .cancelled : .stopping
            job.recipe["manifest"] = nil
            job.worker?.control("cancel")
        case "retry":
            job.state = .pending
            job.status = ""
            job.progress = nil
            job.log = []
        default:break
        }
        pump()
    }
    func shutdown(_ done:@escaping ()->Void) {
        closing = true
        prefs.removeObject(forKey:"interrupted")
        let workers = jobs.compactMap(\.worker)
        if workers.isEmpty { done(); return }
        onDrained = done
        for worker in workers { worker.control("cancel") }
    }
}

struct JobProgress:View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ObservedObject var job:Export
    var body:some View {
        HStack(spacing:14) {
            JobArtwork(job:job)
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Text(job.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(job.operation).foregroundStyle(muted)
                    if job.state == .running {
                        Text(job.startedAt,style:.timer).monospacedDigit().foregroundStyle(muted).fixedSize()
                    }
                    if let value = job.displayedProgress { Text(value,format:.percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(purple).contentTransition(reduced ? .identity : .numericText()).animation(reduced ? nil : .easeOut(duration:0.2),value:value) }
                }
                if job.state == .running || job.state == .paused {
                    TransferBar(value:job.displayedProgress,running:job.state == .running)
                }
                HStack(alignment:.top) {
                    if job.state == .saved {
                        Label("Saved",systemImage:"checkmark.circle.fill").fontWeight(.medium).foregroundStyle(.green)
                    } else {
                        Text(job.state.rawValue).fontWeight(.medium).foregroundStyle(job.state == .failed ? Color.red : purple)
                    }
                    Text(job.status).foregroundStyle(muted).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }.font(.callout)
            }
        }.animation(reduced ? nil : .snappy(duration:0.3),value:job.state)
    }
}

struct MediaRow<Item>:Identifiable {
    let id:String
    let title:String?
    var items:[Item]

    static func visible(_ rows:[Self],expanded:Set<String>,identity:(Item)->String) -> [Self] {
        var result = [Self]()
        for row in rows {
            result.append(row)
            if row.title != nil && expanded.contains(row.id) {
                for item in row.items {
                    result.append(Self(id:identity(item),title:nil,items:[item]))
                }
            }
        }
        return result
    }

    static func group(_ items:[Item],metadata:(Item)->Recipe,identity:(Item)->String) -> [Self] {
        var rows = [Self]()
        var indices = [String:Int]()
        for item in items {
            let info = metadata(item)
            if let id = info["playlistID"],let title = info["playlistTitle"] {
                if let i = indices[id] {
                    rows[i].items.append(item)
                } else {
                    indices[id] = rows.count
                    rows.append(Self(id:"playlist-"+id,title:title,items:[item]))
                }
            } else {
                rows.append(Self(id:identity(item),title:nil,items:[item]))
            }
        }
        return rows
    }
}

extension MediaRow where Item == Export {
    var active:Bool { items.contains(where:\.active) }
    var summary:String {
        var labels = ["\(items.filter{$0.state == .saved}.count) of \(items.count) saved"]
        for state in [Export.State.running,.paused,.failed,.cancelled,.recovered,.stopping,.pending] {
            let count = items.filter{$0.state == state}.count
            if count > 0 { labels.append("\(count) "+state.rawValue.lowercased()) }
        }
        return labels.joined(separator:" · ")
    }
}

extension Array where Element == Export {
    var playlistProgress:Double {
        guard !isEmpty else { return 0 }
        return reduce(0.0) { $0 + ($1.displayedProgress ?? 0) } / Double(count)
    }
}

struct PlaylistDisclosure:View {
    let title:String
    let detail:String
    var jobs:[Export] = []
    let expanded:Bool
    let toggle:()->Void

    var body:some View {
        Button(action:toggle) {
            HStack(spacing:14) {
                Image(systemName:expanded ? "chevron.down" : "chevron.right").frame(width:14)
                Image(systemName:"music.note.list").font(.title2).foregroundStyle(purple)
                VStack(alignment:.leading,spacing:6) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(detail).font(.callout).foregroundStyle(muted)
                    if !jobs.isEmpty {
                        TimelineView(.periodic(from:.now,by:0.5)) { _ in
                            TransferBar(value:jobs.playlistProgress,running:true)
                        }
                    }
                }
                Spacer()
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.accessibilityValue(expanded ? "Expanded":"Collapsed").panel(16)
    }
}

private struct PastCurrentTrack:PreferenceKey {
    static var defaultValue:Bool { false }
    static func reduce(value:inout Bool,nextValue:()->Bool) {
        let next = nextValue()
        value = value || next
    }
}

struct MediaList<Item,Header:View,Cell:View>:View {
    let rows:[MediaRow<Item>]
    var current:String? = nil
    var visible = true
    var jumpToTrack:(()->Void)? = nil
    @ViewBuilder let header:()->Header
    @ViewBuilder let cell:(MediaRow<Item>)->Cell
    @State private var jumpRequested = false

    func shortcut(_ icon:String,_ label:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:14,weight:.semibold))
                .frame(width:34,height:34).contentShape(Circle())
        }.help(label).accessibilityLabel(label)
        #if REELHOLT_TEST
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("TestScrollShortcut"))) { note in
            if visible,note.object as? String == label { action() }
        }
        #endif
    }

    var body:some View {
        let currentIndex = rows.firstIndex { $0.id == current }
        let laterIDs = Set(currentIndex.map { rows.dropFirst($0 + 1).map(\.id) } ?? [])
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    header().id("list-top")
                    ForEach(rows) { row in
                        cell(row).background {
                            if laterIDs.contains(row.id) {
                                GeometryReader { bounds in
                                    Color.clear.preference(key:PastCurrentTrack.self,
                                        value:bounds.frame(in:.named("media-viewport")).minY <= 14)
                                }
                            }
                        }.id(row.id)
                    }
                    Color.clear.frame(height:1).id("list-bottom")
                }
                    .frame(maxWidth:820).padding(.horizontal,50).padding(.vertical,32).frame(maxWidth:.infinity)
            }
            .coordinateSpace(name:"media-viewport")
            .overlayPreferenceValue(PastCurrentTrack.self,alignment:.bottomTrailing) { pastCurrent in
                if !rows.isEmpty {
                    VStack(spacing:2) {
                        shortcut("arrow.up.to.line","Scroll to top") { proxy.scrollTo("list-top",anchor:.top) }
                        if let current {
                            shortcut(pastCurrent ? "arrow.up.circle.fill":"arrow.down.circle.fill","Go to current download") {
                                if let jumpToTrack { jumpRequested = true; jumpToTrack() }
                                else { proxy.scrollTo(current,anchor:.center) }
                            }.foregroundStyle(purple)
                        }
                        shortcut("arrow.down.to.line","Scroll to bottom") { proxy.scrollTo("list-bottom",anchor:.bottom) }
                    }.padding(3).background(.regularMaterial,in:Capsule())
                        .overlay(Capsule().stroke(line)).padding(.trailing,10).padding(.bottom,18)
                }
            }
            .onChange(of:visible,initial:true) { _,shown in
                guard shown,let current else { return }
                DispatchQueue.main.async { proxy.scrollTo(current,anchor:.center) }
            }
            .onChange(of:jumpRequested) { _,requested in
                guard requested else { return }
                jumpRequested = false
                if visible,let current {
                    DispatchQueue.main.async { proxy.scrollTo(current,anchor:.center) }
                }
            }
        }
    }
}

struct QueueView:View {
    @ObservedObject var queue:WorkList
    let visible:Bool
    @State private var quickURL:URL?
    @State private var expanded = Set<String>()

    var body:some View {
        let groups = queue.rows
        let rows = MediaRow.visible(groups,expanded:expanded) { $0.id.uuidString }
        let running = queue.jobs.first { $0.state == .running }
        let group = running?.recipe["playlistID"].map { "playlist-"+$0 }
        let closed = group.flatMap { expanded.contains($0) ? nil : $0 }
        MediaList(rows:rows,current:closed ?? running?.id.uuidString,visible:visible,
                  jumpToTrack:closed.map { id in { _ = expanded.insert(id) } }) {
            VStack(alignment:.leading,spacing:20) {
                HStack {
                    Text("Queue").font(.system(size:28,weight:.bold))
                    Spacer()
                    Button("Clear finished") {
                        queue.jobs.removeAll{$0.worker == nil && !$0.active && $0.state != .recovered}
                    }.foregroundStyle(purple)
                }
                if queue.jobs.isEmpty {
                    ContentUnavailableView("No jobs yet",systemImage:"tray",description:Text("Downloads and exports will appear here."))
                }
            }
        } cell: { row in
            if let title = row.title {
                PlaylistDisclosure(title:title,detail:row.summary,jobs:row.active ? row.items : [],
                                   expanded:expanded.contains(row.id)) {
                    expanded.formSymmetricDifference([row.id])
                }
            } else if let job = row.items.first {
                jobDetails(job).panel(17).padding(.leading,job.recipe["playlistID"] == nil ? 0 : 20)
            }
        }
        .quickLookPreview($quickURL)
        .onChange(of:Set(groups.filter(\.active).map(\.id))) { old,new in
            expanded.subtract(old.subtracting(new))
        }
    }

    private func jobDetails(_ job:Export) -> some View {
            VStack(alignment:.leading,spacing:12) {
                JobProgress(job:job)
                HStack(spacing:16) {
                    if job.state == .running || job.state == .pending {
                        Button("Pause") { queue.control(job,"pause") }
                    }
                    if job.state == .paused { Button("Resume") { queue.control(job,"resume") } }
                    if job.active || job.state == .paused {
                        Button("Cancel") { queue.control(job,"cancel") }.disabled(job.state == .stopping)
                    } else if job.state != .saved {
                        if job.status.contains("in Modules") {
                            Button("Open Modules") { queue.jump = .modules }
                        }
                        Button(job.state == .recovered ? "Restart from source" : "Retry") { queue.control(job,"retry") }
                        Button("Dismiss") { queue.jobs.removeAll{$0.id == job.id}; queue.persist() }
                    } else {
                        Button("Quick Look") { quickURL = URL(fileURLWithPath:job.path) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:job.path)]) }
                    }
                }.foregroundStyle(purple)
                if !job.log.isEmpty {
                    DisclosureGroup("Job log") {
                        ScrollView { Text(job.log.joined(separator:"\n")).textSelection(.enabled).font(.system(.caption,design:.monospaced)).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:170)
                    }
                }
                if job.state == .saved && job.recipe["tool"]=="Compress images",let path = job.recipe["source"] {
                    CompareImages(source:path,output:job.path)
                }
                if job.state == .saved && job.recipe["tool"]=="Color palette" {
                    Swatches(path:job.path)
                }
            }
    }
}
