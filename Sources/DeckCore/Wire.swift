import CryptoKit
import Foundation

public struct HTTPRequest: Equatable {
    public enum ParseResult: Equatable { case incomplete, invalid, complete(HTTPRequest, rest: [UInt8]) }
    public var method: String
    public var path: String
    public var headers: [String: String]

    static let maxHeader = 16 * 1024

    public static func parse(_ bytes: [UInt8]) -> ParseResult {
        let end: [UInt8] = [13, 10, 13, 10]
        var split: Int?
        if bytes.count >= 4 {
            for i in 0...(min(bytes.count, maxHeader) - 4) where bytes[i] == 13 && Array(bytes[i..<i + 4]) == end {
                split = i
                break
            }
        }
        guard let split else { return bytes.count >= maxHeader ? .invalid : .incomplete }
        guard let text = String(bytes: bytes[..<split], encoding: .utf8) else { return .invalid }
        var lines = text.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let path = String(first[1].split(separator: "?", omittingEmptySubsequences: false)[0])
        return .complete(HTTPRequest(method: String(first[0]), path: path, headers: headers),
                         rest: Array(bytes[(split + 4)...]))
    }
}

public enum WebSocket {
    public enum Opcode: UInt8 { case continuation = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10 }
    public struct Message: Equatable {
        public var opcode: Opcode
        public var payload: [UInt8]
        public init(opcode: Opcode, payload: [UInt8]) { self.opcode = opcode; self.payload = payload }
    }
    public enum ProtocolError: Error { case unmasked, tooLarge, badFrame }

    public static func acceptKey(_ key: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        return Data(digest).base64EncodedString()
    }

    public static func encode(_ opcode: Opcode, _ payload: Data) -> Data {
        var out = Data([0x80 | opcode.rawValue])
        let n = payload.count
        if n < 126 {
            out.append(UInt8(n))
        } else if n <= 0xFFFF {
            out.append(contentsOf: [126, UInt8(n >> 8), UInt8(n & 0xFF)])
        } else {
            out.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8((n >> shift) & 0xFF)) }
        }
        out.append(payload)
        return out
    }

    /// Decodes client-to-server frames, which must be masked (RFC 6455 5.1).
    public struct Decoder {
        static let maxMessage = 64 * 1024
        private var buffer: [UInt8] = []
        private var partial: Message?
        public init() {}

        public mutating func append(_ bytes: [UInt8]) throws -> [Message] {
            buffer += bytes
            var out: [Message] = []
            while let (fin, opcode, payload) = try nextFrame() {
                if opcode.rawValue >= 8 {
                    guard fin, payload.count <= 125 else { throw ProtocolError.badFrame }
                    out.append(Message(opcode: opcode, payload: payload))
                    continue
                }
                if opcode == .continuation {
                    guard partial != nil else { throw ProtocolError.badFrame }
                    partial!.payload += payload
                } else {
                    guard partial == nil else { throw ProtocolError.badFrame }
                    partial = Message(opcode: opcode, payload: payload)
                }
                guard partial!.payload.count <= Self.maxMessage else { throw ProtocolError.tooLarge }
                if fin { out.append(partial!); partial = nil }
            }
            return out
        }

        private mutating func nextFrame() throws -> (Bool, Opcode, [UInt8])? {
            guard buffer.count >= 2 else { return nil }
            guard buffer[0] & 0x70 == 0, let opcode = Opcode(rawValue: buffer[0] & 0x0F) else {
                throw ProtocolError.badFrame
            }
            guard buffer[1] & 0x80 != 0 else { throw ProtocolError.unmasked }
            var length = Int(buffer[1] & 0x7F), at = 2
            if length == 127 { throw ProtocolError.tooLarge }
            if length == 126 {
                guard buffer.count >= 4 else { return nil }
                length = Int(buffer[2]) << 8 | Int(buffer[3])
                at = 4
            }
            guard length <= Self.maxMessage else { throw ProtocolError.tooLarge }
            guard buffer.count >= at + 4 + length else { return nil }
            let mask = Array(buffer[at..<at + 4])
            let body = buffer[(at + 4)..<(at + 4 + length)].enumerated().map { $1 ^ mask[$0 & 3] }
            let fin = buffer[0] & 0x80 != 0
            buffer.removeFirst(at + 4 + length)
            return (fin, opcode, body)
        }
    }
}

/// What macOS may be keeping from PhoneDeck. A phone can ask to open the setting, never to change it.
public enum Need: String, Sendable { case control, capture }

public enum ClientMessage: Equatable, Sendable {
    /// `version` is that of the page the phone has open; pages before 1.2.1 send none.
    case auth(mac: String, version: String?)
    /// Connecting with six digits: the phone's public value, then its proof that it knows them. See `Pairing`.
    case pair(a: String, version: String?)
    case pairCheck(mac: String)
    case press(UUID)
    case screen(on: Bool)
    case ack
    case click(x: Double, y: Double, right: Bool, count: Int)
    /// Deltas are fractions of the screen size.
    case scroll(x: Double, y: Double, dx: Double, dy: Double)
    /// Asks whether the point is a text field. `n` comes back in the answer.
    case probe(x: Double, y: Double, n: Int)
    /// Deletes backwards, then types.
    case type(delete: Int, text: String)
    /// Asks for the volume, or sets it first. 0 to 1.
    case volume(set: Double?)
    case brightness(set: Double?)
    /// Asks what is playing, or pauses one thing of the list that came back, or plays it again.
    case playing
    case pause(UUID)
    case resume(UUID)

    /// Opens the setting for something macOS has refused, on the computer.
    case allow(Need)

    private struct Raw: Decodable {
        var t: String
        var mac: String?, v: String?, a: String?, id: UUID?, on: Bool?, right: Bool?, count: Int?
        var x: Double?, y: Double?, dx: Double?, dy: Double?, n: Int?, del: Int?, text: String?, set: Double?, key: String?
    }

    public static func decode(_ data: Data) -> ClientMessage? {
        guard let r = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        func unit(_ v: Double) -> Double { min(max(v, 0), 1) }
        func delta(_ v: Double?) -> Double { min(max(v ?? 0, -1), 1) }
        switch r.t {
        case "auth": return r.mac.map { .auth(mac: $0, version: r.v) }
        case "pair": return r.a.map { .pair(a: $0, version: r.v) }
        case "pairCheck": return r.mac.map { .pairCheck(mac: $0) }
        case "press": return r.id.map { .press($0) }
        case "screen": return r.on.map { .screen(on: $0) }
        case "ack": return .ack
        case "allow": return r.key.flatMap(Need.init).map { .allow($0) }
        case "click":
            guard let x = r.x, let y = r.y else { return nil }
            return .click(x: unit(x), y: unit(y), right: r.right ?? false, count: min(max(r.count ?? 1, 1), 3))
        case "scroll":
            guard let x = r.x, let y = r.y else { return nil }
            return .scroll(x: unit(x), y: unit(y), dx: delta(r.dx), dy: delta(r.dy))
        case "volume": return .volume(set: r.set.map(unit))
        case "playing": return .playing
        case "pause": return r.id.map { .pause($0) }
        case "resume": return r.id.map { .resume($0) }
        case "brightness": return .brightness(set: r.set.map(unit))
        case "probe":
            guard let x = r.x, let y = r.y, let n = r.n else { return nil }
            return .probe(x: unit(x), y: unit(y), n: n)
        case "type":
            // Control characters would act as keys the phone never offered; only return and tab are typed.
            let clean = String((r.text ?? "").prefix(1000)).filter {
                $0 == "\n" || $0 == "\t" || !$0.unicodeScalars.contains { $0.properties.generalCategory == .control }
            }
            return .type(delete: min(max(r.del ?? 0, 0), 500), text: clean)
        default: return nil
        }
    }
}
