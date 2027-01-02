// Development only, not part of the app bundle: serves the phone page with a fake deck and
// synthetic frames, and prints what the phone sends.
import AppKit
import DeckCore

let page = try Data(contentsOf: URL(fileURLWithPath: "Resources/index.html"))
let server = DeckServer(token: "devkey", page: page)
setvbuf(stdout, nil, _IOLBF, 0)

/// GRID=4x3 sets columns and rows.
let grid = (ProcessInfo.processInfo.environment["GRID"] ?? "3x3").split(separator: "x").compactMap { Int($0) }
func layout() -> String {
    let deck = DeckConfig.starter().pages[0]
    let buttons = deck.buttons.map { b -> [String: Any] in
        ["id": b.id.uuidString, "dial": b.title == "재생/정지" ? "playing" : b.title == "음소거" ? "brightness" : b.title.hasPrefix("소리 ") ? "volume" : false, "title": b.title, "color": b.color, "emoji": "🎛"]
    }
    let more = [["id": UUID().uuidString, "title": "아주 긴 이름을 가진 버튼 <b>테스트</b>", "color": "#1F8A70", "emoji": "🚀"]]
    let json: [String: Any] = ["t": "layout", "cols": grid[0], "rows": grid[1], "pages": [
        ["id": UUID().uuidString, "name": deck.name, "buttons": buttons],
        ["id": UUID().uuidString, "name": "작업", "buttons": more],
        ["id": UUID().uuidString, "name": "빈 페이지", "buttons": []],
    ]]
    return String(decoding: try! JSONSerialization.data(withJSONObject: json), as: UTF8.self)
}

func jpeg(_ n: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1000, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.darkGray.setFill(); NSRect(x: 0, y: 0, width: 1600, height: 1000).fill()
    for i in 0..<16 { for j in 0..<10 where (i + j) % 2 == 0 {
        NSColor(hue: CGFloat(i) / 16, saturation: 0.6, brightness: 0.8, alpha: 1).setFill()
        NSRect(x: i * 100, y: j * 100, width: 100, height: 100).fill()
    } }
    ("frame \(n)" as NSString).draw(at: NSPoint(x: 600, y: 450), withAttributes: [
        .font: NSFont.boldSystemFont(ofSize: 90), .foregroundColor: NSColor.white])
    return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])!
}

var watching = 0, count = 0
server.onClients = { print("clients \($0) watching \($1)"); let w = $1; DispatchQueue.main.async { watching = w } }
server.onState = { print("state \($0)") }
server.onEvent = { id, m in
    print("event \(m)")
    server.fake(m, id)
    if case .press(let b) = m {
        server.reply(#"{"t":"result","id":"\#(b)","ok":true}"#, to: id)
    }
}
// The top third of the fake screen acts as a text field; the middle answers later the further right it is touched (up to 0.3 s).
extension DeckServer {
    func fake(_ m: ClientMessage, _ id: ClientID) {
        if case .probe(let x, let y, let n) = m {
            DispatchQueue.main.asyncAfter(deadline: .now() + (y > 0.33 ? x * 0.3 : 0)) {
                self.reply(#"{"t":"probe","n":\#(n),"text":\#(y < 0.66)}"#, to: id)
            }
        }
        if case .playing = m {
            let items: [[String: Any]] = [("Safari", "아주 긴 제목의 영상 <b>테스트</b> – 두 줄을 넘어가면 잘려야 하는 제목이에요. 정말로 아주아주 길어요", "ok"), ("음악", "밤편지 – 아이유", "ok"),
                ("Chrome", "", "script"), ("Spotify", "멈춰 둔 노래", "paused"), ("TV", "", "allow"), ("Discord", "", "no")].map { ["id": UUID().uuidString, "app": $0.0, "title": $0.1, "state": $0.2] }
            reply(String(decoding: try! JSONSerialization.data(withJSONObject: ["t": "playing", "items": items]), as: UTF8.self), to: id)
        }
        if case .pause(let i) = m { reply(#"{"t":"paused","id":"\#(i)","ok":true,"on":false}"#, to: id) }
        if case .resume(let i) = m { reply(#"{"t":"paused","id":"\#(i)","ok":true,"on":true}"#, to: id) }
        if case .volume(nil) = m { reply(#"{"t":"volume","level":0.4}"#, to: id) }
        if case .brightness(nil) = m { reply(#"{"t":"brightness","level":0.7}"#, to: id) }
        if case .click(_, let y, _, _) = m {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.reply(#"{"t":"field","on":\#(y < 0.66)}"#, to: id) }
        }
    }
}
server.setLayout(layout())
server.start(port: UInt16(ProcessInfo.processInfo.environment["PORT"] ?? "") ?? 8799)
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
    if watching > 0 { count += 1; server.sendFrame(jpeg(count)) }
}
RunLoop.main.run()
