import AppKit
import Combine
import DeckCore
import ImageIO
import SystemConfiguration

@MainActor
final class AppModel: ObservableObject {
    @Published var config: DeckConfig { didSet { if config != oldValue { scheduleSave() } } }
    @Published private(set) var serverState: DeckServer.State = .stopped
    @Published private(set) var phones = 0
    /// Six digits that connect a phone, while they work.
    @Published private(set) var code: (code: String, until: Date)?
    @Published private(set) var watching = 0
    @Published private(set) var canCapture = CGPreflightScreenCaptureAccess()
    @Published private(set) var canControl = AXIsProcessTrusted()
    @Published var notice: String?
    @Published private(set) var shortcuts: [String] = []

    @Published private(set) var wallpaper: NSImage?

    private let wallpaperURL: URL
    private let file: ConfigFile
    private let fieldQueue = DispatchQueue(label: "phonedeck.fields", qos: .userInteractive)
    private let server: DeckServer
    private let streamer = ScreenStreamer()
    private let playing = NowPlaying()
    private var saveTask: Task<Void, Never>?

    init() {
        // PHONEDECK_HOME keeps development runs away from the real settings.
        let dir = ProcessInfo.processInfo.environment["PHONEDECK_HOME"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appendingPathComponent("PhoneDeck")
        file = ConfigFile(directory: dir)
        wallpaperURL = dir.appendingPathComponent("wallpaper.jpg")
        var message: String?
        let initial: DeckConfig
        do {
            let loaded = try file.load()
            initial = loaded.config
            if let backup = loaded.backup {
                message = "설정 파일을 읽을 수 없어 새로 만들었어요. 이전 파일은 \(backup.lastPathComponent)에 남겨 뒀어요."
            }
        } catch {
            initial = .starter()
            message = "설정을 읽거나 저장할 수 없어요: \(error.localizedDescription)"
        }
        func resource(_ name: String, _ ext: String) -> Data? {
            Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? Data(contentsOf: $0) }
        }
        config = initial
        server = DeckServer(token: initial.token, page: resource("index", "html") ?? Data("index.html missing".utf8),
                            icon: resource("touch-icon", "png"))
        notice = message
        connectCallbacks()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        useWallpaper(try? Data(contentsOf: wallpaperURL))
        server.setLayout(layoutJSON())
        server.start(port: config.port)
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }

    private func connectCallbacks() {
        server.onState = { [weak self] state in Task { @MainActor in self?.serverState = state } }
        server.onCode = { [weak self] code in DispatchQueue.main.async { self?.code = code } }
        server.onClients = { [weak self] phones, watching in
            DispatchQueue.main.async {
                guard let self else { return }
                self.phones = phones
                self.watching = watching
                self.streamer.setActive(watching > 0)
            }
        }
        // The main queue keeps clicks and scrolls in the order they were made.
        server.onEvent = { [weak self] client, message in
            DispatchQueue.main.async { self?.handle(message, from: client) }
        }
        streamer.onFrame = { [server] in server.sendFrame($0) }
        streamer.onError = { [server] text, need in
            var m: [String: Any] = ["t": "screenError", "message": text]; m["allow"] = need?.rawValue
            server.tellWatchers(Self.json(m))
        }
    }

    private func tellPlaying(_ client: DeckServer.ClientID) async {
        let items = await playing.list().map { i -> [String: Any] in
            var out: [String: Any] = ["id": i.id.uuidString, "app": i.app, "title": i.title, "state": i.state.rawValue]; out["icon"] = i.icon
            return out
        }
        server.reply(Self.json(["t": "playing", "items": items]), to: client)
    }

    private func handle(_ message: ClientMessage, from client: DeckServer.ClientID) {
        do {
            switch message {
            case .press(let id):
                Task {
                    var reply: [String: Any] = ["t": "result", "id": id.uuidString, "ok": true]
                    do {
                        guard let button = config.button(id: id) else { throw ActionError("맥에서 삭제된 버튼이에요") }
                        try await ActionRunner.run(button.action)
                    } catch {
                        reply["ok"] = false
                        reply["message"] = error.localizedDescription; reply["allow"] = (error as? ActionError)?.need?.rawValue
                    }
                    server.reply(Self.json(reply), to: client)
                }
            case .click(let x, let y, let right, let count):
                try InputPoster.click(x: x, y: y, right: right, count: count)
                // Search buttons and the like move the cursor into a field a moment after the click.
                fieldQueue.asyncAfter(deadline: .now() + 0.35) { [server] in
                    server.reply(#"{"t":"field","on":\#(FieldFinder.focusIsField())}"#, to: client)
                }
            case .probe(let x, let y, let n):
                let p = InputPoster.point(x, y)
                fieldQueue.async { [server] in
                    server.reply(#"{"t":"probe","n":\#(n),"text":\#(FieldFinder.isField(at: p))}"#, to: client)
                }
            case .volume(let level):
                if let level { try SystemVolume.set(level) }
                else { server.reply(Self.json(["t": "volume", "level": try SystemVolume.get()]), to: client) }
            case .brightness(let level):
                if let level { try ScreenBrightness.set(level) }
                else { server.reply(Self.json(["t": "brightness", "level": try ScreenBrightness.get()]), to: client) }
            case .playing: Task { await tellPlaying(client) }
            case .pause(let id), .resume(let id):
                let on = message == .resume(id)
                Task {
                    var reply: [String: Any] = ["t": "paused", "id": id.uuidString, "ok": true, "on": on]
                    do { if try await !playing.set(id, playing: on) { return await tellPlaying(client) } }
                    catch { reply["ok"] = false; reply["message"] = error.localizedDescription }
                    server.reply(Self.json(reply), to: client)
                }
            case .type(let delete, let text):
                try InputPoster.type(delete: delete, text: text)
            case .scroll(let x, let y, let dx, let dy):
                try InputPoster.scroll(x: x, y: y, dx: dx, dy: dy)
            case .allow(let need): if !need.granted { PermissionHelper.ask(need) }
            case .auth, .pair, .pairCheck, .screen, .ack: break
            }
        } catch {
            let dial: String? = switch message {
            case .volume(nil): "volume"
            case .brightness(nil): "brightness"
            default: nil
            }
            if let dial { return server.reply(Self.json(["t": dial, "message": error.localizedDescription]), to: client) }
            var m: [String: Any] = ["t": "error", "message": error.localizedDescription]; m["allow"] = (error as? ActionError)?.need?.rawValue
            server.reply(Self.json(m), to: client)
        }
    }

    // MARK: Saving and pushing

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { flush() }
        }
    }

    func flush() {
        saveTask?.cancel()
        do { try file.save(config) } catch { notice = "저장하지 못했어요: \(error.localizedDescription)" }
        server.setLayout(layoutJSON())
    }

    private func layoutJSON() -> String {
        Self.json(["t": "layout", "names": config.showTitles, "cols": config.columns,
                   "rows": config.rows, "pages": config.pages.map { page -> [String: Any] in
            ["id": page.id.uuidString, "name": page.name, "buttons": page.buttons.map { b -> [String: Any] in
                var out: [String: Any] = ["id": b.id.uuidString, "title": b.title, "color": b.color]
                switch b.action {
                case .media(.volumeUp), .media(.volumeDown): out["dial"] = "volume"
                case .media(.brightnessUp), .media(.brightnessDown): out["dial"] = "brightness"
                case .media(.playPause): out["dial"] = "playing"
                default: break
                }
                if case .emoji(let e) = b.icon { out["emoji"] = e }
                let dark = HexColor.isLight(b.color)
                if dark { out["dark"] = true }
                if let img = IconRenderer.dataURL(for: b.icon, dark: dark) { out["img"] = img }
                return out
            }]
        }])
    }

    private static func json(_ object: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: Connection

    func retryServer() { server.start(port: config.port) }

    func resetPairing() {
        config.token = Auth.randomHex(bytes: 32)
        server.withdrawCode()
        server.setToken(config.token)
        flush()
    }

    var hostName: String? { (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" } }

    var ipAddress: String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: [(String, String)] = []
        for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let i = item?.pointee, let address = i.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let name = String(cString: i.ifa_name), ip = String(cString: host)
            if name.hasPrefix("en"), LocalNetwork.isPrivateIPv4(ip), !ip.hasPrefix("169.254") { found.append((name, ip)) }
        }
        // With a cable and Wi-Fi both in use, the phone has to reach the one that leads to the router.
        let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let main = global?["PrimaryInterface"] as? String
        return (found.first { $0.0 == main } ?? found.min { $0.0 < $1.0 })?.1
    }

    /// What to type on the phone before the digits.
    var address: String? {
        guard case .ready(let port) = serverState, let host = ipAddress ?? hostName else { return nil }
        return "http://\(host):\(port)"
    }

    func offerCode() { server.offerCode() }
    func withdrawCode() { server.withdrawCode() }

    func pairingURL(useIP: Bool) -> String? {
        guard case .ready(let port) = serverState,
              let host = useIP ? ipAddress : (hostName ?? ipAddress) else { return nil }
        return "http://\(host):\(port)/#k=\(config.token)"
    }

    // MARK: Permissions

    private func refreshPermissions() {
        let capture = CGPreflightScreenCaptureAccess(), control = AXIsProcessTrusted()
        if capture != canCapture { canCapture = capture }
        if control != canControl { canControl = control }
    }

    func loadShortcuts() { Task { shortcuts = await ActionRunner.listShortcuts() } }

    // MARK: Background

    /// Copies a phone-sized version of the picture; the original file is only read.
    func setWallpaper(_ source: URL) {
        Task {
            let jpeg = await Task.detached { Self.phoneSized(source) }.value
            guard let jpeg else { notice = "이 사진은 열 수 없어요. 다른 사진을 골라 주세요."; return }
            do {
                try jpeg.write(to: wallpaperURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: wallpaperURL.path)
                useWallpaper(jpeg)
            } catch { notice = "배경을 저장하지 못했어요: \(error.localizedDescription)" }
        }
    }

    func clearWallpaper() {
        do {
            if FileManager.default.fileExists(atPath: wallpaperURL.path) { try FileManager.default.removeItem(at: wallpaperURL) }
            useWallpaper(nil)
        } catch { notice = "배경을 바꾸지 못했어요: \(error.localizedDescription)" }
    }

    private func useWallpaper(_ jpeg: Data?) {
        wallpaper = jpeg.flatMap(NSImage.init(data:))
        let url: Any = wallpaper == nil ? NSNull() : "data:image/jpeg;base64," + jpeg!.base64EncodedString()
        server.setBackground(Self.json(["t": "background", "img": url]))
    }

    nonisolated private static func phoneSized(_ url: URL) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2400]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    // MARK: Editing

    func test(_ button: DeckButton) {
        Task {
            do { try await ActionRunner.run(button.action) } catch { notice = error.localizedDescription }
        }
    }

    func addPage() -> UUID {
        let page = DeckPage(name: "페이지 \(config.pages.count + 1)")
        config.pages.append(page)
        return page.id
    }

    func addButton(to pageID: UUID) -> UUID? {
        guard let i = config.pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        let b = DeckButton(title: "새 버튼", icon: .symbol("star.fill"), color: "#3A3F4B", action: .none)
        config.pages[i].buttons.append(b)
        return b.id
    }

    func removeButton(_ id: UUID) {
        for i in config.pages.indices { config.pages[i].buttons.removeAll { $0.id == id } }
    }

    func move(_ id: UUID, onto target: UUID, in pageID: UUID) {
        guard let p = config.pages.firstIndex(where: { $0.id == pageID }) else { return }
        config.pages[p].move(id, onto: target)
    }

    func shift(_ id: UUID, by offset: Int, in pageID: UUID) {
        guard let p = config.pages.firstIndex(where: { $0.id == pageID }) else { return }
        config.pages[p].shift(id, by: offset)
    }
}
