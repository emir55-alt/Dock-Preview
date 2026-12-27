import AppKit
import ScreenCaptureKit

enum WinState: Sendable { case visible, otherSpace, minimized }

struct WinInfo {
    let id: CGWindowID
    let title: String
    let frame: CGRect   // points, y down from the top edge of the main screen
    var state: WinState = .visible
    var fullscreen = false
    var pid: pid_t = 0
}

/// Windows of an app: first the visible ones on the current Space (front to back), then those on other Spaces
/// (fullscreen too), then minimized ones. At most `limit` in total. Fast, without ScreenCaptureKit.
func listWindows(pid: pid_t, limit: Int = 12) -> [WinInfo] { listWindows(pids: [pid], limit: limit) }
func listWindows(pids: Set<pid_t>, limit: Int) -> [WinInfo] {
    guard let arr = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
    var out: [WinInfo] = []
    for d in arr {
        guard let pid = (d["kCGWindowOwnerPID"] as? Int).map({ pid_t($0) }), pids.contains(pid),
              (d["kCGWindowLayer"] as? Int) == 0,
              ((d["kCGWindowAlpha"] as? Double) ?? 1) > 0.01,
              let num = d["kCGWindowNumber"] as? Int,
              let bd = d["kCGWindowBounds"] as? [String: CGFloat],
              let rect = CGRect(dictionaryRepresentation: bd as CFDictionary),
              rect.width >= 100, rect.height >= 60 else { continue }
        // In fullscreen, macOS keeps the title bar as a window of its own (layer 0, full width, ~68 pt high). It lacks the
        // mark of a real window, so it goes. Otherwise a thin strip would show up as a tile.
        // A save dialog is a window of its own too, but belongs to the one it is attached to.
        if let f = SkyLight.flags(CGWindowID(num)), !f.real, rect.height < 100 || SkyLight.isAttached(CGWindowID(num)) { continue }
        out.append(WinInfo(id: CGWindowID(num), title: (d["kCGWindowName"] as? String) ?? "", frame: rect,
                           fullscreen: SkyLight.flags(CGWindowID(num))?.fullscreen ?? false, pid: pid))
        if out.count == limit { break }
    }
    guard out.count < limit,
          let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return out }
    let seen = Set(out.map(\.id))
    var other: [WinInfo] = [], mini: [WinInfo] = []
    for d in all {
        guard let pid = (d["kCGWindowOwnerPID"] as? Int).map({ pid_t($0) }), pids.contains(pid),
              (d["kCGWindowLayer"] as? Int) == 0,
              (d["kCGWindowIsOnscreen"] as? Bool) != true,
              let num = d["kCGWindowNumber"] as? Int, !seen.contains(CGWindowID(num)),
              let bd = d["kCGWindowBounds"] as? [String: CGFloat],
              let rect = CGRect(dictionaryRepresentation: bd as CFDictionary),
              rect.width >= 100, rect.height >= 60,
              let f = SkyLight.flags(CGWindowID(num)), f.real else { continue }   // ghost windows end here
        let w = WinInfo(id: CGWindowID(num), title: (d["kCGWindowName"] as? String) ?? "", frame: rect,
                        state: f.minimized ? .minimized : .otherSpace, fullscreen: f.fullscreen, pid: pid)
        if f.minimized { if !f.orderedIn { mini.append(w) } }
        else if f.orderedIn { other.append(w) }
    }
    return Array((out + other + mini).prefix(limit))
}

struct Thumb: @unchecked Sendable {   // CGImage is immutable
    let id: CGWindowID
    let image: CGImage
}
struct ThumbRequest: Sendable {
    let id: CGWindowID
    let pixelWidth: Int
    let pixelHeight: Int
}

/// Captures the images one after another (SCWindow is not Sendable) and delivers each at once. Visible windows through
/// ScreenCaptureKit. It can't do minimized, fullscreen or other Spaces (error -3811): SkyLight does those, last.
@concurrent
func captureThumbs(_ reqs: [ThumbRequest], deliver: @escaping @Sendable @MainActor (Thumb) -> Void) async {
    struct Source: @unchecked Sendable { let window: SCWindow }   // only read
    let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    var rest: [ThumbRequest] = []
    await withTaskGroup(of: ThumbRequest?.self) { group in   // returns what failed
        var running = 0
        for r in reqs {
            guard let w = content?.windows.first(where: { $0.windowID == r.id }) else { rest.append(r); continue }
            let source = Source(window: w)
            if running == 6 {   // ⌘Tab can hold 80 windows
                running -= 1
                if let done = await group.next(), let failed = done { rest.append(failed) }
            }
            running += 1
            group.addTask {
                if Task.isCancelled { return nil }
                let cfg = SCStreamConfiguration()
                cfg.width = r.pixelWidth
                cfg.height = r.pixelHeight
                cfg.showsCursor = false
                cfg.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: source.window)
                guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) else { return r }
                if !Task.isCancelled { await deliver(Thumb(id: r.id, image: img)) }
                return nil
            }
        }
        for await failed in group { if let failed { rest.append(failed) } }
    }
    for r in rest {
        if Task.isCancelled { return }
        if let t = await OffscreenCapture.thumb(r), !Task.isCancelled { await deliver(t) }
    }
}
