import Foundation

@main struct SetupSmoke {
    static func main() throws {
        let setup = RuntimeSetup()
        let root = Runtime.root
        let records = root.appendingPathComponent("order")
        func waitForSetup() {
            let limit = Date().addingTimeInterval(20)
            while setup.current != nil && Date() < limit {
                RunLoop.main.run(until:Date().addingTimeInterval(0.05))
            }
            precondition(setup.current == nil,setup.detail)
        }
        setup.begin()
        precondition(setup.presented && setup.current == .node)
        let original = setup.selectedMB
        precondition(original > 0 && setup.sizeLabel(.node).contains("download"))
        setup.selection.insert(.whisper)
        precondition(setup.selectedMB == original + Module.whisper.downloadMB)
        setup.selection.remove(.whisper)
        waitForSetup()
        precondition(setup.failure == .python && !setup.ready,setup.detail)
        setup.next()
        waitForSetup()
        precondition(setup.ready && setup.pending.isEmpty,setup.detail)
        let deadline = Date().addingTimeInterval(5)
        while setup.totalBytes == nil && Date() < deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        precondition(setup.selectedMB == original)
        precondition(setup.diskBytes.count == 6 && (setup.totalBytes ?? 0) > 0,setup.diskLabel)
        precondition(setup.totalBytes == setup.diskBytes.values.reduce(0,+))
        precondition(setup.sizeLabel(.node).contains("on disk"))
        precondition(setup.sizeLabel(.whisper).contains("download"))
        print("Selection estimates and measured module sizes passed")
        let order = try String(contentsOf:records,encoding:.utf8)
        precondition(order == "node\npython\npython\ndownloader\nffmpeg\nwebp\naria2\n",order)
        setup.presented = false
        setup.begin()
        precondition(!setup.presented && setup.ready)
        setup.begin(.whisper)
        waitForSetup()
        precondition(setup.versions[.whisper] == "test" && setup.pending.isEmpty)
        precondition(setup.selectedMB == Module.whisper.downloadMB)
        setup.presented = false
        setup.begin(.demucs)
        waitForSetup()
        precondition(setup.versions[.demucs] == "test")
        try FileManager.default.removeItem(at:root.appendingPathComponent("demucs/lib/numpy/__init__.py"))
        setup.refresh()
        precondition(setup.versions[.demucs] == nil)
        setup.presented = false
        setup.begin(.demucs)
        waitForSetup()
        precondition(setup.versions[.demucs] == "test")
        print("Missing Demucs NumPy detection and repair passed")
        setup.presented = false
        setup.begin(.node)
        waitForSetup()
        precondition(setup.failure == nil && setup.pending.isEmpty)
        print("First launch order, failed Python retry, relaunch, optional install and manual update passed")
    }
}
