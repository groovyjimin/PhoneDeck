import CryptoKit
import Foundation
import Network

/// One port: serves the phone page over HTTP and the control channel over WebSocket.
/// All state lives on `queue`; every callback is delivered there.
public final class DeckServer: @unchecked Sendable {
    public typealias ClientID = UUID
    public enum State: Equatable, Sendable { case stopped, ready(UInt16), failed(String) }

    public var onEvent: ((ClientID, ClientMessage) -> Void)?
    /// (connected, watching the screen)
    public var onClients: ((Int, Int) -> Void)?
    public var onState: ((State) -> Void)?
    /// The digits to show and when they stop working. Nil once they were used, ran out or were guessed at too often.
    public var onCode: (((code: String, until: Date)?) -> Void)?

    private final class Client {
        let id = UUID()
        let connection: NWConnection
        var http: [UInt8] = []
        var decoder: WebSocket.Decoder?
        var nonce = ""
        var authed = false
        /// Shared with a phone that is connecting with digits, until it proves that it knew them.
        var pairKey: (key: String, code: String)?
        /// Has a page open from before pages could renew themselves.
        var outdated = false
        var watching = false
        var inFlight = 0
        var sentFrame = 0
        init(_ c: NWConnection) { connection = c }
    }

    private let queue = DispatchQueue(label: "phonedeck.server")
    private let page: Data
    private let icon: Data?
    /// Nil when the page does not carry its version.
    private let version: String?
    private var token: String
    private var offer: (code: String, tries: Int)?
    private var layout = ""
    private var background = ""
    private var listener: NWListener?
    private var clients: [ClientID: Client] = [:]
    private var latestFrame: Data?
    private var frameNumber = 0
    private static let maxInFlight = 2
    private static let maxClients = 32

    public init(token: String, page: Data, icon: Data? = nil) {
        self.token = token
        self.icon = icon
        let mark = "__VERSION__", html = String(decoding: page, as: UTF8.self)
        if html.contains(mark) {
            let v = SHA256.hash(data: page).prefix(6).map { String(format: "%02x", $0) }.joined()
            version = v
            self.page = Data(html.replacingOccurrences(of: mark, with: v).utf8)
        } else {
            version = nil
            self.page = page
        }
    }

    // MARK: Control

    /// Port 0 picks a free port (tests).
    public func start(port: UInt16) {
        queue.async { [self] in
            listener?.cancel()
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            tcp.enableKeepalive = true
            tcp.keepaliveIdle = 10
            tcp.keepaliveInterval = 5
            tcp.keepaliveCount = 3
            let params = NWParameters(tls: nil, tcp: tcp)
            params.allowLocalEndpointReuse = true
            // IPv4 only: a Mac often has a globally routable IPv6 address.
            (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            do {
                let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port) ?? .any)
                l.newConnectionHandler = { [weak self] in self?.accept($0) }
                l.stateUpdateHandler = { [weak self, weak l] state in
                    switch state {
                    case .ready: self?.onState?(.ready(l?.port?.rawValue ?? port))
                    case .failed(let e), .waiting(let e):
                        l?.cancel()
                        self?.onState?(.failed(e == .posix(.EADDRINUSE)
                            ? "포트 \(port)을 다른 앱이 쓰고 있어요." : e.localizedDescription))
                    default: break
                    }
                }
                listener = l
                l.start(queue: queue)
            } catch {
                onState?(.failed(error.localizedDescription))
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            dropAll()
            onState?(.stopped)
        }
    }

    /// Replaces the pairing key and disconnects every phone.
    public func setToken(_ new: String) {
        queue.async { [self] in token = new; dropAll() }
    }

    /// Lets one phone connect with six new digits for two minutes. Earlier digits stop working.
    public func offerCode() {
        queue.async { [self] in
            let code = Pairing.newCode()
            offer = (code, Pairing.maxTries)
            onCode?((code, Date(timeIntervalSinceNow: Pairing.lifetime)))
            queue.asyncAfter(deadline: .now() + Pairing.lifetime) { [weak self] in
                if self?.offer?.code == code { self?.endOffer() }
            }
        }
    }

    public func withdrawCode() { queue.async { [self] in if offer != nil { endOffer() } } }

    private func endOffer() { offer = nil; onCode?(nil) }

    public func setLayout(_ json: String) {
        queue.async { [self] in
            layout = json
            for c in clients.values where c.authed && !c.outdated { text(json, to: c) }
        }
    }

    /// Kept apart from the layout, so that edits do not send the picture again.
    public func setBackground(_ json: String) {
        queue.async { [self] in
            background = json
            for c in clients.values where c.authed { text(json, to: c) }
        }
    }

    public func reply(_ json: String, to id: ClientID) {
        queue.async { [self] in if let c = clients[id], c.authed { text(json, to: c) } }
    }

    public func tellWatchers(_ json: String) {
        queue.async { [self] in for c in clients.values where c.watching { text(json, to: c) } }
    }

    public func sendFrame(_ jpeg: Data) {
        queue.async { [self] in
            latestFrame = jpeg
            frameNumber += 1
            clients.values.forEach(pumpFrame)
        }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard clients.count < Self.maxClients, case .hostPort(let host, _) = connection.endpoint,
              case .ipv4(let ip) = host,
              LocalNetwork.isPrivateIPv4(ip.rawValue.map(String.init).joined(separator: ".")) else {
            connection.cancel()
            return
        }
        let c = Client(connection)
        clients[c.id] = c
        connection.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .failed, .cancelled: self.drop(c)
            default: break
            }
        }
        connection.start(queue: queue)
        receive(c)
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak c] in
            if let self, let c, !c.authed { self.drop(c) }
        }
    }

    private func drop(_ c: Client) {
        guard clients.removeValue(forKey: c.id) != nil else { return }
        c.connection.cancel()
        if c.authed { report() }
    }

    private func dropAll() { Array(clients.values).forEach(drop) }

    private func report() {
        let watching = clients.values.filter(\.watching).count
        if watching == 0 { latestFrame = nil }
        onClients?(clients.values.filter(\.authed).count, watching)
    }

    private func receive(_ c: Client) {
        c.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, self.clients[c.id] != nil else { return }
            if let data { self.consume(Array(data), from: c) }
            if done || error != nil { self.drop(c); return }
            if self.clients[c.id] != nil { self.receive(c) }
        }
    }

    private func consume(_ bytes: [UInt8], from c: Client) {
        if c.decoder != nil { return frames(bytes, from: c) }
        c.http += bytes
        switch HTTPRequest.parse(c.http) {
        case .incomplete: return
        case .invalid: respond(c, "400 Bad Request", "text/plain", Data())
        case .complete(let request, let rest):
            c.http = []
            guard request.method == "GET" else {
                return respond(c, "405 Method Not Allowed", "text/plain", Data())
            }
            switch request.path {
            case "/": respond(c, "200 OK", "text/html; charset=utf-8", page)
            case "/icon.png" where icon != nil: respond(c, "200 OK", "image/png", icon!)
            case "/ws":
                guard request.headers["upgrade"]?.lowercased() == "websocket",
                      let key = request.headers["sec-websocket-key"] else {
                    return respond(c, "400 Bad Request", "text/plain", Data())
                }
                let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                    + "Sec-WebSocket-Accept: \(WebSocket.acceptKey(key))\r\n\r\n"
                c.connection.send(content: Data(head.utf8), completion: .idempotent)
                c.decoder = WebSocket.Decoder()
                c.nonce = Auth.randomHex(bytes: 16)
                text(#"{"t":"hello","nonce":"\#(c.nonce)"}"#, to: c)
                if !rest.isEmpty { frames(rest, from: c) }
            default: respond(c, "404 Not Found", "text/plain", Data())
            }
        }
    }

    private func respond(_ c: Client, _ status: String, _ type: String, _ body: Data) {
        let csp = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
            + "img-src 'self' data: blob:; connect-src 'self' ws:; base-uri 'none'; frame-ancestors 'none'"
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n"
            + "Content-Security-Policy: \(csp)\r\nConnection: close\r\n\r\n"
        c.connection.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true,
                          completion: .contentProcessed { [weak self, weak c] _ in
            // Let the peer close first so the body is not cut off.
            self?.queue.asyncAfter(deadline: .now() + 1) { if let self, let c { self.drop(c) } }
        })
    }

    private func frames(_ bytes: [UInt8], from c: Client) {
        do {
            for message in try c.decoder!.append(bytes) {
                guard clients[c.id] != nil else { return }
                switch message.opcode {
                case .text: handle(Data(message.payload), from: c)
                case .ping: send(.pong, Data(message.payload), to: c)
                case .close: send(.close, Data(message.payload.prefix(2)), to: c); drop(c)
                default: break
                }
            }
        } catch { drop(c) }
    }

    private func handle(_ data: Data, from c: Client) {
        guard let message = ClientMessage.decode(data) else { return }
        guard c.authed else {
            switch message {
            case .pair(let a, let opened): return pair(c, a, opened)
            case .pairCheck(let mac): return finishPairing(c, mac)
            default: break
            }
            guard case .auth(let mac, let opened) = message, Auth.verify(mac, token: token, nonce: c.nonce) else {
                let bye = WebSocket.encode(.text, Data(#"{"t":"denied"}"#.utf8))
                c.connection.send(content: bye, completion: .contentProcessed { [weak self, weak c] _ in
                    if let self, let c { self.drop(c) }
                })
                return
            }
            // A phone keeps its page open while the app is updated, and an old page misreads newer messages.
            if let version, let opened, opened != version { return text(#"{"t":"reload"}"#, to: c) }
            c.authed = true
            c.outdated = version != nil && opened == nil
            text(#"{"t":"ok"}"#, to: c)
            if c.outdated {
                text(Self.renewLayout, to: c)
                return report()
            }
            if !background.isEmpty { text(background, to: c) }
            if !layout.isEmpty { text(layout, to: c) }
            report()
            return
        }
        if c.outdated {
            if case .press = message { text(#"{"t":"error","message":"\#(Self.renew)"}"#, to: c) }
            if case .screen(true) = message { text(#"{"t":"screenError","message":"\#(Self.renew)"}"#, to: c) }
            return
        }
        switch message {
        case .auth, .pair, .pairCheck: break
        case .ack:
            c.inFlight = max(0, c.inFlight - 1)
            pumpFrame(c)
        case .screen(let on):
            guard c.watching != on else { return }
            c.watching = on
            c.inFlight = 0
            c.sentFrame = 0
            report()
            pumpFrame(c)
        default: onEvent?(c.id, message)
        }
    }

    private func pair(_ c: Client, _ a: String, _ opened: String?) {
        if let version, opened != version { return text(#"{"t":"reload"}"#, to: c) }
        guard c.pairKey == nil else { return drop(c) } // one guess for each connection
        guard let offer, offer.tries > 0 else {
            if offer != nil { endOffer() }
            return refuse(c, "이 숫자는 이제 쓸 수 없어요. 맥에서 새 숫자를 받아 주세요.")
        }
        self.offer?.tries -= 1
        guard let answer = Pairing.answer(to: a, nonce: c.nonce, code: offer.code) else { return drop(c) }
        c.pairKey = (answer.key, offer.code)
        text(#"{"t":"pair","b":"\#(answer.b)"}"#, to: c)
    }

    private func finishPairing(_ c: Client, _ mac: String) {
        guard let shared = c.pairKey else { return drop(c) }
        guard let offer, offer.code == shared.code, Auth.verify(mac, token: shared.key, nonce: "phone") else {
            if offer?.tries == 0 { endOffer() }
            return refuse(c, offer == nil ? "이 숫자는 이제 쓸 수 없어요. 맥에서 새 숫자를 받아 주세요."
                : "숫자가 맞지 않아요. 맥에 보이는 숫자를 확인해 주세요.")
        }
        let sealed = Pairing.seal(token, key: shared.key)
        text(#"{"t":"paired","box":"\#(sealed.box)","mac":"\#(sealed.mac)"}"#, to: c)
        endOffer()
    }

    private func refuse(_ c: Client, _ why: String) { text(#"{"t":"pairNo","message":"\#(why)"}"#, to: c) }

    private static let renew = "새 버전이 나왔어요. 이 페이지를 닫았다가 다시 열어 주세요"
    /// An old page cannot reload itself, but it can show one large button that says what to do.
    private static let renewLayout = #"{"t":"layout","names":true,"cols":1,"rows":1,"pages":[{"id":"renew","name":"PhoneDeck","buttons":"#
        + ##"[{"id":"00000000-0000-0000-0000-000000000000","title":"\##(renew)","color":"#2F6FDE","emoji":"🔄"}]}]}"##

    /// Sends the newest frame only when the phone has room for it. Older frames are skipped,
    /// and the acknowledgement path guarantees the final frame still arrives.
    private func pumpFrame(_ c: Client) {
        guard c.watching, c.inFlight < Self.maxInFlight, c.sentFrame < frameNumber, let latestFrame else { return }
        c.inFlight += 1
        c.sentFrame = frameNumber
        send(.binary, latestFrame, to: c)
    }

    private func text(_ json: String, to c: Client) { send(.text, Data(json.utf8), to: c) }
    private func send(_ op: WebSocket.Opcode, _ payload: Data, to c: Client) {
        c.connection.send(content: WebSocket.encode(op, payload), completion: .idempotent)
    }
}
