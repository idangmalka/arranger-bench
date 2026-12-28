#if DEBUG
import AppKit
import BenchCore

/// Development aid: `BENCH_SNAPSHOT=<folder> ArrangerBench <files>` opens the files, draws each workspace to a PNG and exits.
/// Needed where screen recording is not permitted. Not compiled into release builds.
enum DebugSnapshot {
    @MainActor static func runIfAsked(_ model: AppModel) {
        guard let dir = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] else { return }
        Task {
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(for: .seconds(1.2))
                guard let v = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil })?.contentView?.superview,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no window"); return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
            @MainActor func sheet(_ name: String) async {
                guard let v = NSApp.windows.first(where: { $0.sheetParent != nil })?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no sheet"); return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
            @MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)); while model.busy != nil { try? await Task.sleep(for: .seconds(0.1)) } }
            NSApp.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["BENCH_DARK"] == nil ? .aqua : .darkAqua)
            let small = ProcessInfo.processInfo.environment["BENCH_SMALL"] != nil
            NSApp.windows.first { $0.isVisible }?.setContentSize(small ? NSSize(width: 1000, height: 680) : NSSize(width: 1240, height: 800))
            print("clean at launch:", !model.isDirty, "undo:", model.canUndo)
            await shot("empty")
            model.open(CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) })
            await wait(0.5)
            if let c = model.styleChoice {
                await wait(0.8); await sheet("style-chooser"); model.styleChoice = nil; await wait(0.6)
                model.openStyle(c.entries[0]); await wait(0.5); model.workspace = .styles; await shot("korg-style")
            }
            print("notice:", model.notice.map { "\($0.title) \($0.lines)" } ?? "none")
            model.notice = nil
            model.workspace = .samples
            model.autoLoop(); await wait(0.3)
            print("loops:", model.current.zones.map { $0.validLoop.map { "\($0.start)-\($0.end)" } ?? "none" })
            model.notice = nil
            await shot("samples")
            model.export = .samples
            await shot("export-samples-behind"); await sheet("export-samples")
            model.export = nil
            // Removing the selected sample while its inspector is open once crashed the app.
            let n = model.current.zones.count
            if let last = model.current.zones.last { model.selection = [last.id]; await wait(0.4); model.remove([last.id]); await wait(0.4) }
            print("removed one:", model.current.zones.count == n - 1, model.undoTitle)
            model.undo(); print("undone:", model.current.zones.count == n)
            model.workspace = .styles
            model.select(PartID(.variation, 1)); model.track = .drum
            await shot("styles")
            model.export = .style
            await wait(0.8); await sheet("export-style")
            model.export = nil
            model.select(PartID(.variation, 1, 2))
            await shot("styles-empty")
            model.select(PartID(.variation, 1)); model.togglePlay()
            for i in 0..<6 { await wait(1); print("play \(i + 1)s progress:", model.stylePlayer.progress ?? -1, "notice:", model.notice?.title ?? "none") }
            exit(0)
        }
    }
}
#endif
