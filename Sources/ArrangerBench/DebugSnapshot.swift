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
            model.workspace = .samples
            await shot("empty")
            model.open(CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) })
            try? await Task.sleep(for: .seconds(1.5))
            print("notice:", model.notice.map { "\($0.title) \($0.lines)" } ?? "none")
            model.notice = nil
            model.workspace = .samples
            model.autoLoop()
            print("loops:", model.current.zones.map { $0.validLoop.map { "\($0.start)-\($0.end)" } ?? "none" })
            model.notice = nil
            await shot("samples")
            model.workspace = .styles
            model.select(PartID(.variation, 1)); model.track = .drum
            await shot("styles")
            model.track = .acc2
            model.select(PartID(.variation, 1, 2))
            await shot("styles-empty")
            model.undo(); model.select(PartID(.variation, 1)); model.togglePlay()
            for i in 0..<7 { try? await Task.sleep(for: .seconds(1)); print("play \(i + 1)s progress:", model.stylePlayer.progress ?? -1, "playing:", model.playing, "notice:", model.notice?.title ?? "none") }
            exit(0)
        }
    }
}
#endif
