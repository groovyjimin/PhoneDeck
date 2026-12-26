import CryptoKit
import Foundation

public enum Auth {
    public static func randomHex(bytes: Int) -> String {
        var rng = SystemRandomNumberGenerator()
        return (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
    }

    public static func response(token: String, nonce: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(nonce.utf8), using: SymmetricKey(data: Data(token.utf8)))
            .map { String(format: "%02x", $0) }.joined()
    }

    public static func verify(_ mac: String, token: String, nonce: String) -> Bool {
        let a = Array(mac.utf8), b = Array(response(token: token, nonce: nonce).utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

public enum LocalNetwork {
    public static func isPrivateIPv4(_ address: String) -> Bool {
        let p = address.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard p.count == 4 else { return false }
        switch (p[0], p[1]) {
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31): return true
        default: return false
        }
    }
}
