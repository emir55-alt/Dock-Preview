import AppKit

// Private SkyLight functions (dlsym, nil if missing). Needed to recognize windows that are neither visible on the
// current Space nor reachable through Accessibility (fullscreen, other Space, minimized).
// Found by probing, as of macOS 27.2:
//  - Real user windows carry bit 0x0200_0000_0000_0000 in their window tags (0x0100… is missing while a dialog is
//    attached). Hidden ghost windows
//    (closed settings windows, for example) don't, although they stay in CGWindowList.
//  - Bit 0x1000_0000_0000_0000 = minimized. Bit 0x0000_0400_0000_0000 = fullscreen (two data points).
//  - "orderedIn": 1 for real windows on other Spaces, 0 for minimized ones.
enum SkyLight {
    private typealias Conn = @convention(c) () -> Int32
    private typealias GetTags = @convention(c) (Int32, UInt32, UnsafeMutablePointer<UInt64>, Int32) -> Int32
    private typealias OrderedIn = @convention(c) (Int32, UInt32, UnsafeMutablePointer<UInt8>) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let conn: Int32? = {
        guard let h = handle, let s = dlsym(h, "CGSMainConnectionID") else { return nil }
        return unsafeBitCast(s, to: Conn.self)()
    }()
    private static let getTags: GetTags? = handle.flatMap { dlsym($0, "SLSGetWindowTags") }.map { unsafeBitCast($0, to: GetTags.self) }
    private static let orderedIn: OrderedIn? = handle.flatMap { dlsym($0, "SLSWindowIsOrderedIn") }.map { unsafeBitCast($0, to: OrderedIn.self) }

    struct Flags { let real: Bool; let minimized: Bool; let fullscreen: Bool; let orderedIn: Bool }

    static func flags(_ id: CGWindowID) -> Flags? {
        guard let c = conn, let gt = getTags, let oi = orderedIn else { return nil }
        var tags: UInt64 = 0, ord: UInt8 = 0
        guard gt(c, id, &tags, 64) == 0, oi(c, id, &ord) == 0 else { return nil }
        return Flags(real: tags & 0x0200_0000_0000_0000 != 0,
                     minimized: tags & 0x1000_0000_0000_0000 != 0,
                     fullscreen: tags & 0x0000_0400_0000_0000 != 0,
                     orderedIn: ord != 0)
    }

    private typealias Query = @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    private typealias Result = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias Advance = @convention(c) (CFTypeRef) -> Bool
    private typealias Parent = @convention(c) (CFTypeRef) -> UInt32
    private static func sym<T>(_ name: String, _ t: T.Type) -> T? { handle.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: t) } }
    private static let query = sym("SLSWindowQueryWindows", Query.self), result = sym("SLSWindowQueryResultCopyWindows", Result.self)
    private static let advance = sym("SLSWindowIteratorAdvance", Advance.self), parent = sym("SLSWindowIteratorGetParentID", Parent.self)

    /// Is the window attached to another one (a save dialog)?
    static func isAttached(_ id: CGWindowID) -> Bool {
        guard let c = conn, let q = query?(c, [NSNumber(value: id)] as CFArray, 1)?.takeRetainedValue(),
              let i = result?(q)?.takeRetainedValue(), advance?(i) == true else { return false }
        return (parent?(i) ?? 0) != 0
    }

    // MARK: Focus one window (switches the Space too), like AltTab: SLPSSetFrontProcessWithOptions + key window event.
    private struct PSN { var hi: UInt32 = 0; var lo: UInt32 = 0 }
    private typealias GetPSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private typealias SetFront = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> Int32
    private typealias PostEvent = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int32
    private static let getPSN: GetPSN? = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW).flatMap { dlsym($0, "GetProcessForPID") }.map { unsafeBitCast($0, to: GetPSN.self) }   // old Carbon function, not callable from Swift directly
    private static let setFront: SetFront? = handle.flatMap { dlsym($0, "_SLPSSetFrontProcessWithOptions") }.map { unsafeBitCast($0, to: SetFront.self) }
    private static let postEvent: PostEvent? = handle.flatMap { dlsym($0, "SLPSPostEventRecordTo") }.map { unsafeBitCast($0, to: PostEvent.self) }

    /// Focuses exactly this window, on another Space too (macOS switches there). false if the symbols are missing.
    @discardableResult
    static func focus(id: CGWindowID, pid: pid_t) -> Bool {
        guard let gp = getPSN, let sf = setFront, let pe = postEvent else { return false }
        var psn = PSN()
        guard gp(pid, &psn) == 0 else { return false }
        _ = sf(&psn, id, 0x200)   // userGenerated
        var wid = id
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        memcpy(&bytes[0x3c], &wid, MemoryLayout<UInt32>.size)
        memset(&bytes[0x20], 0xff, 0x10)
        bytes[0x08] = 0x01; _ = pe(&psn, &bytes)
        bytes[0x08] = 0x02; _ = pe(&psn, &bytes)
        return true
    }
}

/// Live image of a window that is not on screen (minimized, fullscreen, other Space): asks the window server directly,
/// like AltTab. Measured on macOS 27.2: 6 to 15 ms at full resolution,
/// and the content keeps running even while minimized. If two processes capture this way at once, both hang for seconds:
/// hence a serial queue of its own, never the main thread. If it hangs, only these images are missing (last image or icon).
nonisolated enum OffscreenCapture {
    private typealias Conn = @convention(c) () -> Int32
    private typealias Capture = @convention(c) (Int32, UnsafeMutablePointer<UInt32>, UInt32, UInt32) -> Unmanaged<CFArray>?
    private static let queue = DispatchQueue(label: "offscreen-capture", qos: .userInitiated)
    private static let symbols: (Int32, Capture)? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(h, "CGSMainConnectionID"), let f = dlsym(h, "SLSHWCaptureWindowList") else { return nil }
        return (unsafeBitCast(c, to: Conn.self)(), unsafeBitCast(f, to: Capture.self))
    }()

    static func thumb(_ r: ThumbRequest) async -> Thumb? {
        await withCheckedContinuation { done in
            queue.async {
                guard let (conn, capture) = symbols else { done.resume(returning: nil); return }
                var id = r.id
                let options: UInt32 = 1 << 11 | 1 << 8   // no shadow, no clipping, full resolution
                let img = (capture(conn, &id, 1, options)?.takeRetainedValue() as? [CGImage])?.first
                done.resume(returning: img.map { Thumb(id: r.id, image: shrink($0, r.pixelWidth, r.pixelHeight)) })
            }
        }
    }

    /// A fullscreen window is over 20 MB: shrink it to tile size for the cache.
    private static func shrink(_ img: CGImage, _ w: Int, _ h: Int) -> CGImage {
        guard img.width > w, w > 0, h > 0,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        c.interpolationQuality = .high
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? img
    }
}
