import CryptoKit
import XCTest
@testable import DeckCore

final class UnitTests: XCTestCase {
    func masked(_ op: UInt8, _ body: [UInt8], fin: Bool = true) -> [UInt8] {
        let m: [UInt8] = [1, 2, 3, 4]
        return [(fin ? 0x80 : 0) | op, 0x80 | UInt8(body.count)] + m + body.enumerated().map { $1 ^ m[$0 & 3] }
    }

    func testPhonesCanOnlyAskForKnownPermissions() {
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"allow","key":"capture"}"#.utf8)), .allow(.capture))
        for bad in [#"{"t":"allow"}"#, #"{"t":"allow","key":""}"#, #"{"t":"allow","key":"file:///etc"}"#] { XCTAssertNil(ClientMessage.decode(Data(bad.utf8))) }
    }

    func testPhonesCanOnlyNameListedPlayback() {
        let id = UUID()
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"playing"}"#.utf8)), .playing)
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"pause","id":"\#(id)"}"#.utf8)), .pause(id))
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"resume","id":"\#(id)"}"#.utf8)), .resume(id))
        for bad in [#"{"t":"pause"}"#, #"{"t":"resume","id":"1"}"#, #"{"t":"pause","id":"com.apple.Music"}"#] { XCTAssertNil(ClientMessage.decode(Data(bad.utf8))) }
    }

    func testVersions() {
        XCTAssertTrue(AppVersion("1.9.0")! < AppVersion("1.10.0")! && AppVersion("1.4.0")! < AppVersion("2.0.0")!)
        XCTAssertFalse(AppVersion("1.4.0")! < AppVersion("1.4.0")!)
        for bad in ["", "1.4", "1.4.0.1", "1.4.x", "1..0", "-1.4.0", "1.4.0/..", "1.4.99999999"] { XCTAssertNil(AppVersion(bad), bad) }
        func page(_ s: String) -> String? { AppVersion(releasePage: URL(string: s)!)?.description }
        XCTAssertEqual(page("https://github.com/groovyjimin/PhoneDeck/releases/tag/v1.4.0"), "1.4.0")
        XCTAssertNil(page("https://github.com/groovyjimin/PhoneDeck/releases"))
        XCTAssertNil(page("https://github.com/login/v1.4.0"))
        XCTAssertNil(page("https://github.com/groovyjimin/PhoneDeck/releases/tag/1.4.0"))
    }

    func testAcceptKeyMatchesRFC() {
        XCTAssertEqual(WebSocket.acceptKey("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }
    func testDecoderHandlesSplitAndFragmentedFrames() throws {
        var d = WebSocket.Decoder()
        let f = masked(1, Array("hello".utf8))
        XCTAssertEqual(try d.append(Array(f[..<4])), [])
        XCTAssertEqual(try d.append(Array(f[4...])), [.init(opcode: .text, payload: Array("hello".utf8))])
        let two = masked(1, Array("he".utf8), fin: false) + masked(9, [7]) + masked(0, Array("y".utf8))
        XCTAssertEqual(try d.append(two), [.init(opcode: .ping, payload: [7]),
                                          .init(opcode: .text, payload: Array("hey".utf8))])
    }
    func testDecoderRejectsUnmaskedAndHuge() {
        var a = WebSocket.Decoder(); XCTAssertThrowsError(try a.append([0x81, 1, 65]))
        var b = WebSocket.Decoder(); XCTAssertThrowsError(try b.append([0x81, 0xFF]))
    }
    func testHTTPParse() {
        XCTAssertEqual(HTTPRequest.parse(Array("GET / HT".utf8)), .incomplete)
        XCTAssertEqual(HTTPRequest.parse(Array("nonsense\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(HTTPRequest.parse([UInt8](repeating: 65, count: 20000)), .invalid)
        XCTAssertEqual(HTTPRequest.parse(Array("GET /ws?a=1 HTTP/1.1\r\nHost: x\r\n\r\nZ".utf8)),
                       .complete(.init(method: "GET", path: "/ws", headers: ["host": "x"]), rest: [90]))
    }
    func testAuth() {
        // RFC 4231 test case 2
        XCTAssertEqual(Auth.response(token: "Jefe", nonce: "what do ya want for nothing?"),
                       "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        XCTAssertFalse(Auth.verify("", token: "a", nonce: "b"))
    }
    /// Numbers worked out separately in Python, so that the phone, Mac and Windows agree.
    func testPairingMath() {
        let nonce = "00112233445566778899aabbccddeeff", a = "71318e0807c971f671e7cffe0fd331bf9cdb29bc7506715289652d1d08636aa53454e829b4546fa7b04b0c218e36d17c1dd3d375e1806ab52f6a0b8ea1b40db7b7a177de35743c24f3fd3beb7aac8cd51ba950a7d8be54bbd311cda1f5bb2ba134146021d31ea932db07e70ce3fbfd5ecf4e6b39a0d98d0c98e17921e12446da5327b08b700bfb832dea890f3f296728aa588cfa180df23ec56c7e6bd0e48878b87833e343e1551a96ae3cd2909689596a737feff5fbb80163a8a91b38be813e33d28b3a23e71e98c124f27e450a8921d4b986cd05b5e480f4024cb34219825ce5cb423e6311d60e1158efc8f238e1cc9133f5cba42d6cfb4c0be7f77f8a3978"
        let r = Pairing.answer(to: a, nonce: nonce, code: "042917", secret: Array(repeating: 0xF3, count: 32))
        XCTAssertEqual(r?.b, "30e67af8ee2110d20259444edc44ee4f223f14917c61cd93ffe5eb8fabe9a20826b3c6bb6d639f18c2b1495357ab2c214c5abc3782d237d526cd735e23a6030407055e823a9787628f79d086474e830f4744e9d8818b3b93b3611d98d27ec02ff821cba0e401151306f76c45007d06f39a928a8ce8553e7214b8f01b3dae06f3c069b1ea5c19406090859e506198546374f87848dd05968df61d3aff72f681ab776932a35f7a40feb443e3dc04e83d7b7d381c359a2293af9cbd2db25f0e08d4559793a4402d74a9a1808da1b9426521ce064b38002e46b5c6ab70a66028ed75f75e1122fb0f304e411d26c4eb6fe805783eadb55706075469b69c278b058060")
        XCTAssertEqual(r?.key, "fa1606ee174a723eb89bd627e0ce487f720ab03c49becf0272ac7dbbd68f6f03")
        let zero = String(repeating: "0", count: 511), top = "ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404ddef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7edee386bfb5a899fa5ae9f24117c4b1fe649286651ece45b3dc2007cb8a163bf0598da48361c55d39a69163fa8fd24cf5f83655d23dca3ad961c62f356208552bb9ed529077096966d670c354e4abc9804f1746c08ca18217c32905e462e36ce3be39e772c180e86039b2783a2ec07a28fb5c55df06f4c52c9de2bcbf6955817183995497cea956ae515d2261898fa051015728e5a8aacaa68fffffffffffffffe"
        for bad in [zero + "0", zero + "1", top, "", "12", zero + "G"] {
            XCTAssertNil(Pairing.answer(to: bad, nonce: nonce, code: "1"))
        }
    }

    func testPrivateAddresses() {
        for ok in ["10.0.0.1", "192.168.0.4", "172.20.10.2", "127.0.0.1"] { XCTAssertTrue(LocalNetwork.isPrivateIPv4(ok)) }
        for no in ["8.8.8.8", "172.32.0.1", "192.169.0.1", "100.64.0.1", "", "10.0.0"] { XCTAssertFalse(LocalNetwork.isPrivateIPv4(no)) }
    }
    func testMessagesAreClamped() {
        func d(_ s: String) -> ClientMessage? { ClientMessage.decode(Data(s.utf8)) }
        XCTAssertEqual(d(#"{"t":"click","x":-3,"y":9,"count":99}"#), .click(x: 0, y: 1, right: false, count: 3))
        XCTAssertEqual(d(#"{"t":"scroll","x":0.5,"y":0.5,"dy":50}"#), .scroll(x: 0.5, y: 0.5, dx: 0, dy: 1))
        XCTAssertNil(d(#"{"t":"click"}"#)); XCTAssertNil(d("junk")); XCTAssertNil(d(#"{"t":"press","id":"rm -rf"}"#))
    }
    func testVolumeMessages() {
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"volume"}"#.utf8)), .volume(set: nil))
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"volume","set":1.4}"#.utf8)), .volume(set: 1))
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"brightness"}"#.utf8)), .brightness(set: nil))
        XCTAssertEqual(ClientMessage.decode(Data(#"{"t":"brightness","set":-1}"#.utf8)), .brightness(set: 0))
    }
    func testGridSize() throws {
        var config = DeckConfig.starter()
        XCTAssertEqual([config.columns, config.rows], [3, 3])
        config.columns = 4; config.rows = 99
        let saved = try JSONDecoder().decode(DeckConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual([saved.columns, saved.rows], [4, 10])
        config.rows = 0
        XCTAssertEqual(config.rows, 1)
    }
    func testTypingMessages() {
        func d(_ s: String) -> ClientMessage? { ClientMessage.decode(Data(s.utf8)) }
        XCTAssertEqual(d(#"{"t":"type","del":2,"text":"한글 a\n"}"#), .type(delete: 2, text: "한글 a\n"))
        XCTAssertEqual(d(#"{"t":"type","text":"a\u001b\u0008b👨‍👩‍👧"}"#), .type(delete: 0, text: "ab👨‍👩‍👧"))
        XCTAssertEqual(d(#"{"t":"type","del":-4}"#), .type(delete: 0, text: ""))
        XCTAssertEqual(d(#"{"t":"type","del":99999}"#), .type(delete: 500, text: ""))
        XCTAssertEqual(d(#"{"t":"probe","x":2,"y":0.5,"n":7}"#), .probe(x: 1, y: 0.5, n: 7))
        XCTAssertNil(d(#"{"t":"probe","x":0.5,"y":0.5}"#))
    }
    func testWebAddress() {
        XCTAssertEqual(WebAddress.normalize(" youtube.com ")?.absoluteString, "https://youtube.com")
        XCTAssertEqual(WebAddress.normalize("localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(WebAddress.normalize("spotify://x")?.absoluteString, "spotify://x")
        XCTAssertNil(WebAddress.normalize("  "))
    }
    func testHexColor() {
        XCTAssertEqual(HexColor.normalize("#1f8a70"), "#1F8A70")
        XCTAssertEqual(HexColor.normalize(" 1F8A70 "), "#1F8A70")
        XCTAssertEqual(HexColor.normalize("#fa0"), "#FFAA00")
        for bad in ["", "#", "#12", "#1234", "#1F8A7", "#1F8A700", "#GG0000", "red;x", "１２３"] {
            XCTAssertNil(HexColor.normalize(bad), bad)
        }
    }
    func testTitlesAreShownUnlessTurnedOff() throws {
        var config = DeckConfig.starter()
        let old = try JSONEncoder().encode(config)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("hideTitles"))
        XCTAssertTrue(try JSONDecoder().decode(DeckConfig.self, from: old).showTitles)
        config.showTitles = false
        XCTAssertFalse(try JSONDecoder().decode(DeckConfig.self, from: JSONEncoder().encode(config)).showTitles)
    }
    func testLightColors() {
        for c in ["#FFFFFF", "#FFD43B", "#7CFC9A"] { XCTAssertTrue(HexColor.isLight(c), c) }
        for c in ["#000000", "#3A3F4B", "#2F6FDE", "#D6456B", "#C93A32", "#1F8A70", "#6A4FC4", "#B7791F"] {
            XCTAssertFalse(HexColor.isLight(c), c)
        }
    }
    func testIconLibrary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let library = try IconLibrary.load(root.appendingPathComponent("Resources/icons.json"))
        XCTAssertEqual(library.sets.map(\.id), ["solar", "pixelarticons", "withicons-sticker", "vadivam"])
        let solar = library.sets[0]
        XCTAssertFalse(solar.styles.contains("line-dual"))
        XCTAssertTrue(solar.search("", style: "bold").count > 1000)
        XCTAssertEqual(solar.search("camera", style: "bold").first?.name, "camera")
        XCTAssertTrue(solar.search("카메라", style: "bold").contains { $0.name == "camera" })
        XCTAssertEqual(solar.search("zzzz", style: "bold"), [])
        for set in library.sets { for word in ["음악", "home", "달력"] {
            XCTAssertFalse(set.search(word, style: set.styles[0]).isEmpty, set.id + word)
        } }
        XCTAssertFalse(solar.icons[0].svg.contains("currentColor"))
        let icon = DeckIcon.drawing(svg: solar.icons[0].svg, multicolor: false)
        XCTAssertEqual(try JSONDecoder().decode(DeckIcon.self, from: JSONEncoder().encode(icon)), icon)
    }
    func testReorderingButtons() {
        var page = DeckPage(name: "p", buttons: ["a", "b", "c", "d"].map {
            DeckButton(title: $0, icon: .emoji("x"), color: "#000000", action: .none)
        })
        let ids = page.buttons.map(\.id)
        func order() -> String { page.buttons.map(\.title).joined() }
        page.move(ids[0], onto: ids[3]); XCTAssertEqual(order(), "bcda")
        page.move(ids[0], onto: ids[1]); XCTAssertEqual(order(), "abcd")
        page.move(ids[1], onto: ids[1]); page.move(UUID(), onto: ids[1]); XCTAssertEqual(order(), "abcd")
        page.shift(ids[0], by: 1); XCTAssertEqual(order(), "bacd")
        page.shift(ids[0], by: -1); XCTAssertEqual(order(), "abcd")
        XCTAssertFalse(page.canShift(ids[0], by: -1)); XCTAssertFalse(page.canShift(ids[3], by: 1))
        page.shift(ids[0], by: -1); page.shift(ids[3], by: 1); XCTAssertEqual(order(), "abcd")
    }
    func testBrokenConfigIsBackedUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = ConfigFile(directory: dir)
        let first = try file.load()
        XCTAssertNil(first.backup)
        XCTAssertEqual(try file.load().config, first.config)
        let mode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        try Data("{oops".utf8).write(to: file.url)
        let backup = try XCTUnwrap(try file.load().backup)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{oops")
    }
}

final class ServerTests: XCTestCase {
    let token = Auth.randomHex(bytes: 32)
    var server: DeckServer!
    var port: UInt16 = 0

    override func setUp() async throws {
        server = DeckServer(token: token, page: Data("<p>page</p>".utf8))
        let ready = expectation(description: "ready")
        server.onState = { if case .ready(let p) = $0 { self.port = p; ready.fulfill() } }
        server.start(port: 0)
        await fulfillment(of: [ready], timeout: 5)
        server.onState = nil
    }
    override func tearDown() { server.stop() }

    func socket() -> URLSessionWebSocketTask {
        let s = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/ws")!)
        s.resume()
        return s
    }
    func json(_ s: URLSessionWebSocketTask) async throws -> [String: Any] {
        guard case .string(let t) = try await s.receive() else { throw URLError(.badServerResponse) }
        return try JSONSerialization.jsonObject(with: Data(t.utf8)) as! [String: Any]
    }
    func frame(_ s: URLSessionWebSocketTask) async throws -> Data {
        guard case .data(let d) = try await s.receive() else { throw URLError(.badServerResponse) }
        return d
    }
    func login() async throws -> URLSessionWebSocketTask {
        let s = socket()
        let nonce = try await json(s)["nonce"] as! String
        try await s.send(.string(#"{"t":"auth","mac":"\#(Auth.response(token: token, nonce: nonce))"}"#))
        let ok = try await json(s)["t"] as? String
        XCTAssertEqual(ok, "ok")
        return s
    }

    func testServesPage() async throws {
        let (d, r) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/")!)
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "<p>page</p>")
        XCTAssertEqual((r as? HTTPURLResponse)?.statusCode, 200)
    }
    func testPhoneWithAnOldPageIsRenewed() async throws {
        server.stop()
        server = DeckServer(token: token, page: Data("v=__VERSION__".utf8))
        let ready = expectation(description: "ready")
        server.onState = { if case .ready(let p) = $0 { self.port = p; ready.fulfill() } }
        server.onEvent = { _, _ in XCTFail("an old page must not act") }
        server.setLayout(#"{"t":"layout","current":true}"#)
        server.start(port: 0)
        await fulfillment(of: [ready], timeout: 5)
        let (d, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/")!)
        let version = String(decoding: d, as: UTF8.self).dropFirst(2)
        XCTAssertEqual(version.count, 12)
        func open(_ extra: String) async throws -> URLSessionWebSocketTask {
            let s = socket(), nonce = try await json(s)["nonce"] as! String
            try await s.send(.string(#"{"t":"auth","mac":"\#(Auth.response(token: token, nonce: nonce))"\#(extra)}"#))
            return s
        }
        let now = try await open(#","v":"\#(version)""#)
        var t = try await json(now)["t"] as? String
        XCTAssertEqual(t, "ok")
        let current = try await json(now)["current"] as? Bool
        XCTAssertEqual(current, true)
        t = try await json(open(#","v":"0123456789ab""#))["t"] as? String
        XCTAssertEqual(t, "reload")
        let old = try await open("")
        _ = try await json(old)
        let cols = try await json(old)["cols"] as? Int
        XCTAssertEqual(cols, 1)
        try await old.send(.string(#"{"t":"press","id":"\#(UUID())"}"#))
        t = try await json(old)["t"] as? String
        XCTAssertEqual(t, "error")
    }
    func testUnauthenticatedPressIsDenied() async throws {
        server.onEvent = { _, _ in XCTFail("must not reach the app") }
        let s = socket()
        _ = try await json(s)
        try await s.send(.string(#"{"t":"press","id":"\#(UUID())"}"#))
        let answer = try await json(s)["t"] as? String
        XCTAssertEqual(answer, "denied")
        do { _ = try await s.receive(); XCTFail("should be closed") } catch {}
    }
    func testPressReachesApp() async throws {
        let id = UUID(), got = expectation(description: "press")
        server.onEvent = { _, m in XCTAssertEqual(m, .press(id)); got.fulfill() }
        let s = try await login()
        try await s.send(.string(#"{"t":"press","id":"\#(id)"}"#))
        await fulfillment(of: [got], timeout: 3)
    }
    func testLayoutChangeReachesConnectedPhone() async throws {
        let s = try await login()
        server.setLayout(#"{"t":"layout","pages":[]}"#)
        let kind = try await json(s)["t"] as? String
        XCTAssertEqual(kind, "layout")
    }
    func testBackgroundOnlyReachesPairedPhones() async throws {
        server.setBackground(#"{"t":"background","img":null}"#)
        let stranger = socket()
        let hello = try await json(stranger)["t"] as? String
        XCTAssertEqual(hello, "hello")
        try await stranger.send(.string(#"{"t":"auth","mac":"00"}"#))
        let answer = try await json(stranger)["t"] as? String
        XCTAssertEqual(answer, "denied")
        let s = try await login()
        let first = try await json(s)["t"] as? String
        XCTAssertEqual(first, "background")
        server.setBackground(#"{"t":"background","img":"x"}"#)
        let changed = try await json(s)["img"] as? String
        XCTAssertEqual(changed, "x")
    }
    /// What the phone page does: returns the last answer, and the key when the digits were right.
    func pair(_ code: String) async throws -> (String, String?) {
        let s = socket(), nonce = try await json(s)["nonce"] as! String
        let x = [UInt8](repeating: 7, count: 32), a = Pairing.generator(nonce: nonce, code: code).power(x).hex
        try await s.send(.string(#"{"t":"pair","a":"\#(a)"}"#))
        let first = try await json(s)
        guard let b = first["b"] as? String else { return (first["t"] as! String, nil) }
        let z = Big(hex: b)!.power(x).hex
        let key = SHA256.hash(data: Data("PhoneDeck 1|\(nonce)|\(a)|\(b)|\(z)".utf8)).map { String(format: "%02x", $0) }.joined()
        try await s.send(.string(#"{"t":"pairCheck","mac":"\#(Auth.response(token: key, nonce: "phone"))"}"#))
        let last = try await json(s), kind = last["t"] as! String
        guard let box = last["box"] as? String else { return (kind, nil) }
        XCTAssertEqual(last["mac"] as? String, Auth.response(token: key, nonce: "computer|" + box))
        XCTAssertFalse(box.contains(token))
        // Sealing twice gives the text back.
        let bytes = stride(from: 0, to: box.count, by: 2).map { UInt8(box.dropFirst($0).prefix(2), radix: 16)! }
        let mask = (0...2).flatMap { HMAC<SHA256>.authenticationCode(for: Data("box\($0)".utf8), using: SymmetricKey(data: Data(key.utf8))) }
        return (kind, String(decoding: zip(bytes, mask).map { $0 ^ $1 }, as: UTF8.self))
    }
    func offer() async -> String {
        let shown = expectation(description: "code")
        var code = ""
        server.onCode = { if let c = $0?.code { code = c; shown.fulfill() } }
        server.offerCode()
        await fulfillment(of: [shown], timeout: 3)
        server.onCode = nil
        return code
    }
    func testDigitsConnectOnce() async throws {
        let none = try await pair("123456")
        XCTAssertEqual(none.0, "pairNo")
        let code = await offer()
        XCTAssertEqual(code.count, 6)
        let good = try await pair(code)
        XCTAssertEqual(good.0, "paired")
        XCTAssertEqual(good.1, token)
        let again = try await pair(code)
        XCTAssertEqual(again.0, "pairNo")
    }
    func testDigitsStopAfterFiveWrongGuesses() async throws {
        let code = await offer(), wrong = code == "000000" ? "000001" : "000000"
        let ended = expectation(description: "ended")
        server.onCode = { if $0 == nil { ended.fulfill() } }
        for _ in 0..<5 { let r = try await pair(wrong); XCTAssertEqual(r.0, "pairNo") }
        await fulfillment(of: [ended], timeout: 3)
        let late = try await pair(code)
        XCTAssertEqual(late.0, "pairNo")
    }
    func testNewDigitsReplaceOldOnesAndCanBeWithdrawn() async throws {
        let old = await offer()
        var new = await offer()
        if new == old { new = await offer() }
        let first = try await pair(old)
        XCTAssertEqual(first.0, "pairNo")
        server.withdrawCode()
        let second = try await pair(new)
        XCTAssertEqual(second.0, "pairNo")
    }
    func testNewTokenDisconnects() async throws {
        let s = try await login()
        server.setToken("different")
        do { _ = try await s.receive(); XCTFail("should be closed") } catch {}
    }
    func testSlowPhoneSkipsFramesButGetsTheLast() async throws {
        let watching = expectation(description: "watching")
        server.onClients = { if $1 == 1 { watching.fulfill() } }
        let s = try await login()
        try await s.send(.string(#"{"t":"screen","on":true}"#))
        await fulfillment(of: [watching], timeout: 3)
        server.onClients = nil
        for i in 1...50 { server.sendFrame(Data(repeating: UInt8(i), count: 70_000)) }
        let a = try await frame(s), b = try await frame(s)
        XCTAssertEqual([a[0], b[0]], [1, 2])
        XCTAssertEqual(a.count, 70_000)
        try await s.send(.string(#"{"t":"ack"}"#))
        let last = try await frame(s)
        XCTAssertEqual(last[0], 50)
    }
}
