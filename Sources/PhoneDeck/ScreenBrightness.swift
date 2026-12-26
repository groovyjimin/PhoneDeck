import AppKit

/// Brightness of all screens, 0 to 1. The MacBook's own screen and Apple's displays change their backlight.
/// Other monitors offer macOS no control, so their picture is darkened instead; 1 is the monitor's own setting.
@MainActor enum ScreenBrightness {
    // macOS has no public call for this. If a later version drops these, every screen is darkened instead.
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static func call<T>(_ name: String, as type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }
    private static let can = call("DisplayServicesCanChangeBrightness", as: Can.self)
    private static let read = call("DisplayServicesGetBrightness", as: Get.self)
    private static let write = call("DisplayServicesSetBrightness", as: Set.self)

    /// Never fully black, so the Mac stays usable without the phone.
    private static let darkest = 0.15
    private static var dimmed = 1.0
    private static var watching = false

    private static func screens() throws -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success, count > 0 else { throw ActionError("켜져 있는 화면이 없어요") }
        return Array(ids.prefix(Int(count)))
    }
    private static func hasBacklight(_ id: CGDirectDisplayID) -> Bool { read != nil && write != nil && can?(id) == true }

    /// The main screen's, since that is the one the phone shows.
    static func get() throws -> Double {
        let all = try screens(), main = CGMainDisplayID()
        guard let id = hasBacklight(main) ? main : all.contains(main) ? nil : all.first(where: hasBacklight) else { return dimmed }
        var level: Float = 0
        guard read?(id, &level) == 0 else { throw ActionError("밝기를 읽지 못했어요") }
        return Double(level)
    }

    static func set(_ level: Double) throws {
        for id in try screens() where hasBacklight(id) {
            guard write?(id, Float(level)) == 0 else { throw ActionError("밝기를 바꾸지 못했어요") }
        }
        dimmed = level
        darken()
        watch()
    }

    /// The same sixteenth as the brightness keys.
    static func step(_ direction: Double) throws { try set(min(max(((try get() * 16).rounded() + direction) / 16, 0), 1)) }

    private static func darken() {
        CGDisplayRestoreColorSyncSettings() // back to each screen's own colours, which are then scaled
        guard dimmed < 1, let all = try? screens() else { return }
        let scale = Float(darkest + (1 - darkest) * dimmed)
        for id in all where !hasBacklight(id) {
            var r = [Float](repeating: 0, count: 1024), g = r, b = r, count: UInt32 = 0
            guard CGGetDisplayTransferByTable(id, 1024, &r, &g, &b, &count) == .success, count > 1 else { continue }
            CGSetDisplayTransferByTable(id, count, r.map { $0 * scale }, g.map { $0 * scale }, b.map { $0 * scale })
        }
    }

    /// macOS resets the colours after sleep and when a screen is connected. It also does so when this app quits.
    private static func watch() {
        guard !watching else { return }
        watching = true
        let again: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                if dimmed < 1 { darken() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: again)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: again)
    }
}
