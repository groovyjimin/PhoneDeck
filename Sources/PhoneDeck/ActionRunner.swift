import AppKit
import DeckCore

struct ActionError: LocalizedError {
    var errorDescription: String?
    /// The permission that was missing, so that the phone can offer to open its setting.
    var need: Need?
    init(_ text: String, need: Need? = nil) { errorDescription = text; self.need = need }
    static let accessibility = ActionError("맥의 '손쉬운 사용'이 허용되지 않았어요", need: .control)
}

@MainActor
enum ActionRunner {
    static func run(_ action: DeckAction) async throws {
        switch action {
        case .none:
            throw ActionError("아직 동작을 정하지 않은 버튼이에요")
        case .launchApp(let path):
            guard FileManager.default.fileExists(atPath: path) else { throw ActionError("앱을 찾을 수 없어요") }
            _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
        case .openURL(let text):
            guard let url = WebAddress.normalize(text), NSWorkspace.shared.open(url) else {
                throw ActionError("주소를 열 수 없어요")
            }
        case .hotkey(let combo):
            try InputPoster.press(combo)
        case .media(let key):
            switch key {
            case .brightnessUp: try ScreenBrightness.step(1)
            case .brightnessDown: try ScreenBrightness.step(-1)
            case .missionControl: try await ScreenSwitcher.missionControl()
            case .previousScreen: try await ScreenSwitcher.previous()
            case .nextScreen: try await ScreenSwitcher.next()
            default: try InputPoster.press(key)
            }
        case .shortcut(let name):
            try await runShortcut(name)
        }
    }

    static func listShortcuts() async -> [String] {
        guard let result = try? await shortcuts(["list"]), result.status == 0 else { return [] }
        return result.output.split(separator: "\n").map(String.init).sorted()
    }

    private static func runShortcut(_ name: String) async throws {
        guard !name.isEmpty else { throw ActionError("단축어를 골라 주세요") }
        let result = try await shortcuts(["run", name])
        guard result.status == 0 else { throw ActionError("단축어를 실행하지 못했어요") }
    }

    private static func shortcuts(_ arguments: [String]) async throws -> (status: Int32, output: String) {
        try await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}

/// Posts keyboard and pointer events. macOS drops them silently without Accessibility
/// permission, so every entry point checks first.
@MainActor
enum InputPoster {
    private static func requirePermission() throws {
        guard AXIsProcessTrusted() else { throw ActionError.accessibility }
    }

    static func press(_ combo: KeyCombo) throws {
        var flags: CGEventFlags = []
        if combo.command { flags.insert(.maskCommand) }
        if combo.shift { flags.insert(.maskShift) }
        if combo.option { flags.insert(.maskAlternate) }
        if combo.control { flags.insert(.maskControl) }
        if KeyNames.needsFnFlag(combo.keyCode) { flags.insert(.maskSecondaryFn) }
        try press(combo.keyCode, flags: flags)
    }

    static func press(_ code: UInt16, flags: CGEventFlags) throws {
        try requirePermission()
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Types characters directly, so the result does not depend on the Mac's input source.
    static func type(delete: Int, text: String) throws {
        try requirePermission()
        for _ in 0..<delete { try press(KeyCombo(keyCode: 51)) }
        let source = CGEventSource(stateID: .privateState)
        for character in text {
            if character == "\n" { try press(KeyCombo(keyCode: 36)); continue }
            if character == "\t" { try press(KeyCombo(keyCode: 48)); continue }
            let units = Array(String(character).utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    static func press(_ key: MediaKey) throws {
        try requirePermission()
        // NX_KEYTYPE_* from IOKit/hidsystem/ev_keymap.h
        let code: Int = switch key {
        case .volumeUp: 0
        case .volumeDown: 1
        case .mute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        case .brightnessUp, .brightnessDown, .missionControl, .previousScreen, .nextScreen:
            throw ActionError("키로 하는 동작이 아니에요")
        }
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (code << 16) | (state << 8), data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    static func point(_ x: Double, _ y: Double) -> CGPoint {
        let b = CGDisplayBounds(CGMainDisplayID())
        // Stay inside the last pixel so edge taps do not land on a neighbouring display.
        return CGPoint(x: b.minX + min(x * b.width, b.width - 1), y: b.minY + min(y * b.height, b.height - 1))
    }

    static func click(x: Double, y: Double, right: Bool, count: Int) throws {
        try requirePermission()
        let p = point(x, y)
        let button: CGMouseButton = right ? .right : .left
        let types: [CGEventType] = right ? [.mouseMoved, .rightMouseDown, .rightMouseUp]
            : [.mouseMoved, .leftMouseDown, .leftMouseUp]
        for type in types {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)
            if type != .mouseMoved { event?.setIntegerValueField(.mouseEventClickState, value: Int64(count)) }
            event?.post(tap: .cghidEventTap)
        }
    }

    static func scroll(x: Double, y: Double, dx: Double, dy: Double) throws {
        try requirePermission()
        let b = CGDisplayBounds(CGMainDisplayID())
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point(x, y),
                mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: Int32(dy * b.height), wheel2: Int32(dx * b.width), wheel3: 0)?
            .post(tap: .cghidEventTap)
    }
}
