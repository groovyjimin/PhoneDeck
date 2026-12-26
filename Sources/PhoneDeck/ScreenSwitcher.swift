import AppKit
import DeckCore

/// Mission Control and moving between its screens, the same as swiping on the trackpad.
@MainActor enum ScreenSwitcher {
    // macOS has no public call for moving between screens. It does have shortcuts for it, which people can
    // change or turn off, so the current keys are looked up and a shortcut that is off is on only while it is pressed.
    private typealias IsOn = @convention(c) (Int32) -> Bool
    private typealias Turn = @convention(c) (Int32, Bool) -> Int32
    private typealias Keys = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias Connection = @convention(c) () -> Int32
    private typealias Screens = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func call<T>(_ name: String, as type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }
    private static let isOn = call("CGSIsSymbolicHotKeyEnabled", as: IsOn.self)
    private static let turn = call("CGSSetSymbolicHotKeyEnabled", as: Turn.self)
    private static let keys = call("CGSGetSymbolicHotKeyValue", as: Keys.self)

    /// True when every display has just one screen, so there is nowhere to go. False when macOS does not tell.
    private static func onlyOne() -> Bool {
        guard let connection = call("CGSMainConnectionID", as: Connection.self),
              let displays = call("CGSCopyManagedDisplaySpaces", as: Screens.self)?(connection())?.takeRetainedValue() as? [[String: Any]],
              !displays.isEmpty else { return false }
        return displays.allSatisfy { ($0["Spaces"] as? [Any])?.count == 1 }
    }

    static func missionControl() async throws {
        // Opening it again closes it, as the F3 key does.
        _ = try await NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: .init())
    }

    static func previous() async throws { try await move(79, arrow: 123) }
    static func next() async throws { try await move(81, arrow: 124) }

    private static func move(_ shortcut: Int32, arrow: UInt16) async throws {
        if onlyOne() { throw ActionError("화면이 하나뿐이에요. Mission Control 위쪽의 +로 추가해 주세요") }
        var character: UInt16 = 0, code = arrow, flags: UInt32 = 0
        if keys?(shortcut, &character, &code, &flags) != 0 || code == .max || flags == 0 {
            code = arrow
            flags = UInt32(CGEventFlags([.maskControl, .maskSecondaryFn]).rawValue)
        }
        let wasOff = isOn?(shortcut) == false
        if wasOff { _ = turn?(shortcut, true) }
        defer { if wasOff { _ = turn?(shortcut, false) } }
        try InputPoster.press(code, flags: CGEventFlags(rawValue: UInt64(flags)))
        // macOS reads the shortcut a moment after the key arrives.
        if wasOff { try? await Task.sleep(for: .milliseconds(150)) }
    }
}
