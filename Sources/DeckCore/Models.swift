import Foundation

public enum MediaKey: String, Codable, CaseIterable, Sendable {
    case playPause, next, previous, volumeUp, volumeDown, mute, brightnessUp, brightnessDown
    case missionControl, previousScreen, nextScreen
}

public struct KeyCombo: Codable, Equatable, Sendable {
    public var keyCode: UInt16
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(keyCode: UInt16, command: Bool = false, shift: Bool = false,
                option: Bool = false, control: Bool = false) {
        self.keyCode = keyCode
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    public var label: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
            + (KeyNames.name(for: keyCode) ?? "키 \(keyCode)")
    }
}

public enum DeckAction: Codable, Equatable, Sendable {
    case none
    case launchApp(path: String)
    case hotkey(KeyCombo)
    case openURL(String)
    case media(MediaKey)
    case shortcut(name: String)
}

public enum DeckIcon: Codable, Equatable, Sendable {
    case symbol(String)
    case emoji(String)
    case app(path: String)
    /// Holds the whole drawing, so a button does not depend on the icon library.
    case drawing(svg: String, multicolor: Bool)
}

public struct DeckButton: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var icon: DeckIcon
    public var color: String
    public var action: DeckAction

    public init(id: UUID = UUID(), title: String, icon: DeckIcon, color: String, action: DeckAction) {
        self.id = id
        self.title = title
        self.icon = icon
        self.color = color
        self.action = action
    }
}

public struct DeckPage: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var buttons: [DeckButton]

    public init(id: UUID = UUID(), name: String, buttons: [DeckButton] = []) {
        self.id = id
        self.name = name
        self.buttons = buttons
    }

    /// Puts the button where `target` is now; the ones in between close the gap.
    public mutating func move(_ id: UUID, onto target: UUID) {
        guard id != target, let from = buttons.firstIndex(where: { $0.id == id }),
              let to = buttons.firstIndex(where: { $0.id == target }) else { return }
        buttons.insert(buttons.remove(at: from), at: to)
    }

    public func canShift(_ id: UUID, by offset: Int) -> Bool {
        guard let from = buttons.firstIndex(where: { $0.id == id }) else { return false }
        return buttons.indices.contains(from + offset)
    }

    public mutating func shift(_ id: UUID, by offset: Int) {
        guard canShift(id, by: offset), let from = buttons.firstIndex(where: { $0.id == id }) else { return }
        buttons.insert(buttons.remove(at: from), at: from + offset)
    }
}

public struct DeckConfig: Codable, Equatable, Sendable {
    public var port: UInt16
    public var token: String
    public var pages: [DeckPage]
    /// Missing in files written before this setting existed, which means "shown".
    private var hideTitles: Bool?
    public var showTitles: Bool {
        get { hideTitles != true }
        set { hideTitles = newValue ? nil : true }
    }
    /// Buttons across and down on one phone view. Missing in older files, which means 3 by 3.
    private var gridColumns: Int?, gridRows: Int?
    public static let gridRange = 1...10
    private static func inRange(_ n: Int) -> Int { min(max(n, gridRange.lowerBound), gridRange.upperBound) }
    public var columns: Int {
        get { Self.inRange(gridColumns ?? 3) }
        set { gridColumns = Self.inRange(newValue) }
    }
    public var rows: Int {
        get { Self.inRange(gridRows ?? 3) }
        set { gridRows = Self.inRange(newValue) }
    }

    public init(port: UInt16 = 8787, token: String = Auth.randomHex(bytes: 32), pages: [DeckPage]) {
        self.port = port
        self.token = token
        self.pages = pages
    }

    public func button(id: UUID) -> DeckButton? {
        for page in pages {
            if let found = page.buttons.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    public static func starter() -> DeckConfig {
        func b(_ t: String, _ s: String, _ c: String, _ a: DeckAction) -> DeckButton {
            DeckButton(title: t, icon: .symbol(s), color: c, action: a)
        }
        let safari = "/Applications/Safari.app"
        return DeckConfig(pages: [
            DeckPage(name: "기본", buttons: [
                b("재생/정지", "playpause.fill", "#D6456B", .media(.playPause)),
                b("이전 곡", "backward.fill", "#3A3F4B", .media(.previous)),
                b("다음 곡", "forward.fill", "#3A3F4B", .media(.next)),
                b("소리 줄이기", "speaker.minus.fill", "#2F6FDE", .media(.volumeDown)),
                b("소리 키우기", "speaker.plus.fill", "#2F6FDE", .media(.volumeUp)),
                b("음소거", "speaker.slash.fill", "#2F6FDE", .media(.mute)),
                DeckButton(title: "Safari", icon: .app(path: safari), color: "#3A3F4B",
                           action: .launchApp(path: safari)),
                b("YouTube", "play.rectangle.fill", "#C93A32", .openURL("https://www.youtube.com")),
                b("화면 캡처", "camera.viewfinder", "#1F8A70",
                  .hotkey(KeyCombo(keyCode: 21, command: true, shift: true))),
                b("복사", "doc.on.doc.fill", "#6A4FC4", .hotkey(KeyCombo(keyCode: 8, command: true))),
                b("붙여넣기", "doc.on.clipboard.fill", "#6A4FC4", .hotkey(KeyCombo(keyCode: 9, command: true))),
                b("화면 잠금", "lock.fill", "#B7791F",
                  .hotkey(KeyCombo(keyCode: 12, command: true, control: true))),
            ]),
        ])
    }
}

public enum KeyNames {
    /// Physical key positions, so the result does not depend on the Korean/English input source.
    public static let all: [(code: UInt16, name: String)] = [
        (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"),
        (38, "J"), (40, "K"), (37, "L"), (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"),
        (15, "R"), (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"), (16, "Y"), (6, "Z"),
        (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
        (49, "스페이스"), (36, "↩"), (48, "⇥"), (53, "esc"), (51, "⌫"), (117, "⌦"),
        (123, "←"), (124, "→"), (125, "↓"), (126, "↑"),
        (115, "Home"), (119, "End"), (116, "Page Up"), (121, "Page Down"),
        (27, "-"), (24, "="), (33, "["), (30, "]"), (41, ";"), (39, "'"), (43, ","), (47, "."),
        (44, "/"), (42, "\\"), (50, "`"),
        (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"), (98, "F7"),
        (100, "F8"), (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"),
    ]
    private static let byCode = Dictionary(uniqueKeysWithValues: all.map { ($0.code, $0.name) })
    public static func name(for code: UInt16) -> String? { byCode[code] }

    /// Arrow, navigation and F keys carry the fn flag on real keyboards; system shortcuts check it.
    public static func needsFnFlag(_ code: UInt16) -> Bool {
        [123, 124, 125, 126, 115, 119, 116, 121, 117,
         122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].contains(code)
    }
}

public enum HexColor {
    /// Accepts "#RRGGBB" and "#RGB", with or without "#", and returns "#RRGGBB" in capitals.
    public static func normalize(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.unicodeScalars.allSatisfy({ "0123456789ABCDEF".unicodeScalars.contains($0) }) else { return nil }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        return t.count == 6 ? "#" + t : nil
    }

    /// Light keys get black text and icons; white would be unreadable on them.
    public static func isLight(_ hex: String) -> Bool {
        guard let v = normalize(hex).flatMap({ UInt32($0.dropFirst(), radix: 16) }) else { return false }
        func linear(_ byte: UInt32) -> Double { pow(Double(byte & 255) / 255, 2.2) }
        return 0.2126 * linear(v >> 16) + 0.7152 * linear(v >> 8) + 0.0722 * linear(v) > 0.45
    }
}

public enum WebAddress {
    /// Accepts what people type ("youtube.com", "localhost:3000") as well as full URLs.
    public static func normalize(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.contains("://") || t.lowercased().hasPrefix("mailto:") { return URL(string: t) }
        let local = t.hasPrefix("localhost") || t.hasPrefix("127.0.0.1")
        return URL(string: (local ? "http://" : "https://") + t)
    }
}
