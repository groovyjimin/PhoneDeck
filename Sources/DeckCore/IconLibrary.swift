import Foundation

public struct LibraryIcon: Decodable, Hashable, Sendable {
    public let name: String, style: String, category: String, aliases: [String], body: String

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        name = try c.decode(String.self)
        style = try c.decode(String.self)
        category = try c.decode(String.self)
        aliases = try c.decode([String].self)
        body = try c.decode(String.self)
    }

    /// White, because keys show single-colour icons in white. Multicolour icons keep their own colours.
    public var svg: String {
        #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">"#
            + body.replacingOccurrences(of: "currentColor", with: "#fff") + "</svg>"
    }
}

public struct IconSet: Decodable, Sendable {
    public let id: String, multicolor: Bool, styles: [String], icons: [LibraryIcon]

    /// Every word has to match; exact names come first, then names, then aliases and categories.
    public func search(_ query: String, style: String) -> [LibraryIcon] {
        let pool = icons.filter { $0.style == style }
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        guard !words.isEmpty else { return pool }
        let choices = words.map { KoreanIconWords.english(for: $0) }
        func score(_ icon: LibraryIcon, _ options: [String]) -> Int? {
            let parts = icon.name.split(separator: "-")
            var best: Int?
            for o in options {
                let s: Int? = icon.name == o ? 0 : parts.contains { $0 == o } ? 1 : parts.contains { $0.hasPrefix(o) } ? 2
                    : icon.aliases.contains { $0.lowercased().contains(o) } ? 3
                    : icon.name.contains(o) ? 4 : icon.category.lowercased().contains(o) ? 5 : nil
                if let s { best = min(best ?? s, s) }
            }
            return best
        }
        var found: [(score: Int, icon: LibraryIcon)] = []
        for icon in pool {
            var total = 0, all = true
            for options in choices {
                guard let s = score(icon, options) else { all = false; break }
                total += s
            }
            if all { found.append((total, icon)) }
        }
        return found.sorted { ($0.score, $0.icon.name.count, $0.icon.name) < ($1.score, $1.icon.name.count, $1.icon.name) }.map(\.icon)
    }
}

public struct IconLibrary: Decodable, Sendable {
    public let sets: [IconSet]
    public static func load(_ url: URL) throws -> IconLibrary {
        try JSONDecoder().decode(IconLibrary.self, from: Data(contentsOf: url))
    }
}

/// The icon names are English, so common Korean words are looked up here first.
enum KoreanIconWords {
    static func english(for word: String) -> [String] {
        if word == "home" || word == "house" { return ["home", "house"] }
        guard word.unicodeScalars.contains(where: { $0.value >= 0x1100 }) else { return [word] }
        let hits = table.filter { $0.key == word }.isEmpty
            ? table.filter { $0.key.hasPrefix(word) || word.hasPrefix($0.key) } : table.filter { $0.key == word }
        return hits.isEmpty ? [word] : hits.flatMap(\.value)
    }

    private static let table: [String: [String]] = [
        "집": ["home", "house"], "홈": ["home", "house"], "별": ["star"], "하트": ["heart"], "좋아요": ["like", "heart", "thumb"],
        "설정": ["settings", "gear", "cog"], "검색": ["search", "magnifer", "magnifier"], "돋보기": ["magnifer", "magnifier", "search"],
        "음악": ["music"], "노래": ["music"], "재생": ["play"], "정지": ["stop", "pause"], "일시정지": ["pause"], "녹화": ["record"],
        "소리": ["volume", "sound", "speaker"], "볼륨": ["volume"], "음소거": ["mute", "volume"], "스피커": ["speaker", "volume"],
        "마이크": ["microphone", "mic"], "헤드폰": ["headphones", "headphone"], "카메라": ["camera"], "사진": ["photo", "image", "gallery", "camera"],
        "비디오": ["video", "videocamera"], "영상": ["video", "videocamera"], "영화": ["clapperboard", "movie", "film"], "화면": ["monitor", "screen", "display"],
        "모니터": ["monitor"], "컴퓨터": ["monitor", "laptop", "computer"], "노트북": ["laptop"], "키보드": ["keyboard"], "마우스": ["mouse"],
        "폰": ["phone", "smartphone"], "전화": ["phone", "call"], "아이폰": ["smartphone", "iphone", "phone"], "프린터": ["printer"], "배터리": ["battery"],
        "와이파이": ["wifi", "wi"], "블루투스": ["bluetooth"], "인터넷": ["globe", "global", "wifi"], "지구": ["globe", "global", "earth"], "링크": ["link"],
        "메일": ["mail", "letter", "inbox", "email"], "편지": ["letter", "mail"], "메시지": ["message", "chat"], "채팅": ["chat", "message", "dialog"],
        "알림": ["bell", "notification"], "종": ["bell"], "달력": ["calendar"], "캘린더": ["calendar"], "일정": ["calendar"],
        "시계": ["clock", "watch"], "시간": ["clock"], "알람": ["alarm"], "타이머": ["timer", "stopwatch"],
        "파일": ["file", "document"], "문서": ["document", "file"], "폴더": ["folder"], "메모": ["note", "notes"], "노트": ["notebook", "note"],
        "저장": ["save", "diskette", "download"], "복사": ["copy"], "붙여넣기": ["clipboard", "paste"], "잘라내기": ["scissors", "cut"], "가위": ["scissors"],
        "삭제": ["trash", "delete"], "휴지통": ["trash", "bin"], "편집": ["edit", "pen", "pencil"], "펜": ["pen"], "연필": ["pencil", "pen"],
        "추가": ["add", "plus"], "더하기": ["plus", "add"], "빼기": ["minus"], "닫기": ["close", "x"], "확인": ["check"], "체크": ["check"],
        "취소": ["cancel", "close", "undo"], "되돌리기": ["undo"], "새로고침": ["refresh", "restart", "reload"], "다운로드": ["download"], "업로드": ["upload"],
        "공유": ["share"], "잠금": ["lock"], "자물쇠": ["lock"], "열쇠": ["key"], "비밀번호": ["password", "key"], "보안": ["shield", "security"], "방패": ["shield"],
        "전원": ["power"], "번개": ["bolt", "lightning", "zap"], "불": ["fire", "flame"], "전구": ["lightbulb", "bulb", "lamp"], "조명": ["lamp", "lightbulb"],
        "해": ["sun"], "태양": ["sun"], "달": ["moon"], "구름": ["cloud"], "비": ["rain", "umbrella"], "눈": ["eye", "snowflake"], "날씨": ["weather", "cloud", "sun"],
        "사람": ["user", "people"], "사용자": ["user"], "친구": ["users", "user"], "웃음": ["smile"], "얼굴": ["face", "smile"], "손": ["hand"],
        "게임": ["gamepad", "game"], "주사위": ["dice"], "트로피": ["trophy", "cup"], "왕관": ["crown"], "선물": ["gift"], "로켓": ["rocket"],
        "코드": ["code"], "터미널": ["terminal", "command"], "버그": ["bug"], "데이터": ["database", "server"], "서버": ["server"], "로봇": ["robot", "bot"],
        "차트": ["chart", "graph"], "그래프": ["chart", "graph"], "돈": ["money", "dollar", "wallet"], "지갑": ["wallet"], "카드": ["card"],
        "쇼핑": ["cart", "bag", "shop"], "장바구니": ["cart"], "가방": ["bag", "suitcase", "briefcase"], "회사": ["buildings", "building", "briefcase"],
        "지도": ["map"], "위치": ["location", "pin", "map"], "자동차": ["car"], "버스": ["bus"], "비행기": ["plane", "airplane"], "자전거": ["bicycle", "bike", "bicycling"],
        "커피": ["coffee", "cup", "tea"], "음식": ["food", "fork", "chef"], "책": ["book"], "학교": ["school", "square-academic", "graduation"],
        "고양이": ["cat"], "강아지": ["dog"], "동물": ["paw", "cat", "dog"], "꽃": ["flower"], "나무": ["tree"], "잎": ["leaf"],
        "그림": ["palette", "paint", "gallery"], "붓": ["brush", "paint"], "색": ["palette", "color"], "화살표": ["arrow"], "위": ["up"], "아래": ["down"],
        "왼쪽": ["left"], "오른쪽": ["right"], "약": ["pill", "medical"], "병원": ["hospital", "medical"], "운동": ["dumbbell"], "망치": ["hammer"], "도구": ["tool", "wrench", "hammer"],
    ]
}
