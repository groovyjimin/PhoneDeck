import CryptoKit
import Foundation

/// Connects a phone with six digits instead of the QR code.
///
/// Six digits are easy to guess once somebody holds data to test guesses against, and the network is not
/// encrypted. So both sides run a password-authenticated key exchange (CPace-like, over RFC 3526 group 14):
/// listening reveals nothing about the digits or the key, and each connection can try only one guess.
/// The phone page and the Windows app do the same sums.
public enum Pairing {
    public static let lifetime: TimeInterval = 120
    static let maxTries = 5

    static func newCode() -> String { String(format: "%06d", Int.random(in: 0..<1_000_000)) }

    /// The computer's half: its public value and the shared key. Nil when the phone's value is not usable.
    static func answer(to a: String, nonce: String, code: String, secret: [UInt8]? = nil) -> (b: String, key: String)? {
        guard a.utf8.count == 512, let theirs = Big(hex: a), theirs.isUsable else { return nil }
        let mine = secret ?? (0..<32).map { _ in UInt8.random(in: 0...255) }
        let b = generator(nonce: nonce, code: code).power(mine).hex
        return (b, hex(SHA256.hash(data: Data("PhoneDeck 1|\(nonce)|\(a)|\(b)|\(theirs.power(mine).hex)".utf8))))
    }

    static func generator(nonce: String, code: String) -> Big {
        var bytes: [UInt8] = []
        for i in 0..<8 { bytes += SHA256.hash(data: Data("PhoneDeck 1|\(nonce)|\(code)|\(i)".utf8)) }
        return Big(bytes: bytes).power([2])
    }

    /// Hides the pairing key on its way to the phone, and proves that it came from this computer.
    static func seal(_ token: String, key: String) -> (box: String, mac: String) {
        let plain = Array(token.utf8)
        var stream: [UInt8] = []
        for i in 0...(plain.count / 32) {
            stream += HMAC<SHA256>.authenticationCode(for: Data("box\(i)".utf8), using: SymmetricKey(data: Data(key.utf8)))
        }
        let box = hex(zip(plain, stream).map { $0 ^ $1 })
        return (box, Auth.response(token: key, nonce: "computer|" + box))
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}

/// A number below the group's prime. Only what the exchange needs: powers, by Montgomery multiplication.
struct Big: Equatable {
    private static let n = 64
    private static let prime: [UInt32] = limbs("ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404ddef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7edee386bfb5a899fa5ae9f24117c4b1fe649286651ece45b3dc2007cb8a163bf0598da48361c55d39a69163fa8fd24cf5f83655d23dca3ad961c62f356208552bb9ed529077096966d670c354e4abc9804f1746c08ca18217c32905e462e36ce3be39e772c180e86039b2783a2ec07a28fb5c55df06f4c52c9de2bcbf6955817183995497cea956ae515d2261898fa051015728e5a8aacaa68ffffffffffffffff")
    /// 2^4096 mod p, which takes numbers into Montgomery form.
    private static let square: [UInt32] = {
        var x = [UInt32](repeating: 0, count: n)
        x[0] = 1
        for _ in 0..<4096 { x = twice(x) }
        return x
    }()

    private var v: [UInt32]

    init(bytes: [UInt8]) {
        v = Self.limbs(bytes.map { String(format: "%02x", $0) }.joined())
        // The prime starts with 64 set bits, so one subtraction is enough.
        if !Self.less(v, Self.prime) { v = Self.minus(v, Self.prime) }
    }

    init?(hex: String) {
        guard hex.utf8.count == Self.n * 8, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        v = Self.limbs(hex)
    }

    var hex: String { v.reversed().map { String(format: "%08x", $0) }.joined() }

    /// 0, 1 and p-1 would give a shared key that anybody can work out.
    var isUsable: Bool {
        var one = [UInt32](repeating: 0, count: Self.n)
        one[0] = 1
        return Self.less(one, v) && Self.less(v, Self.minus(Self.prime, one))
    }

    func power(_ exponent: [UInt8]) -> Big {
        var one = [UInt32](repeating: 0, count: Self.n)
        one[0] = 1
        let base = Self.times(v, Self.square)
        var r = Self.times(one, Self.square)
        for byte in exponent {
            for bit in (0..<8).reversed() {
                r = Self.times(r, r)
                if byte >> bit & 1 == 1 { r = Self.times(r, base) }
            }
        }
        var out = self
        out.v = Self.times(r, one)
        return out
    }

    private static func limbs(_ hex: String) -> [UInt32] {
        let h = Array(hex)
        return (0..<n).map { UInt32(String(h[(h.count - 8 * ($0 + 1))..<(h.count - 8 * $0)]), radix: 16)! }
    }

    private static func less(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        for i in (0..<n).reversed() where a[i] != b[i] { return a[i] < b[i] }
        return false
    }

    private static func minus(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var r = a, borrow: Int64 = 0
        for i in 0..<n {
            let d = Int64(a[i]) - Int64(b[i]) + borrow
            r[i] = UInt32(truncatingIfNeeded: d)
            borrow = d >> 32
        }
        return r
    }

    private static func twice(_ a: [UInt32]) -> [UInt32] {
        var r = a, carry: UInt32 = 0
        for i in 0..<n { r[i] = a[i] << 1 | carry; carry = a[i] >> 31 }
        return carry == 1 || !less(r, prime) ? minus(r, prime) : r
    }

    /// a·b / 2^2048 mod p. The prime ends in 32 set bits, so its Montgomery factor is 1.
    private static func times(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var t = [UInt32](repeating: 0, count: n + 2)
        func add(_ x: UInt32, _ y: [UInt32]) {
            var carry: UInt64 = 0
            for j in 0..<n {
                let s = UInt64(x) * UInt64(y[j]) + UInt64(t[j]) + carry
                t[j] = UInt32(truncatingIfNeeded: s)
                carry = s >> 32
            }
            let s = UInt64(t[n]) + carry
            t[n] = UInt32(truncatingIfNeeded: s)
            t[n + 1] &+= UInt32(s >> 32)
        }
        for i in 0..<n {
            add(a[i], b)
            add(t[0], prime)
            t.removeFirst()
            t.append(0)
        }
        let r = Array(t[0..<n])
        return t[n] != 0 || !less(r, prime) ? minus(r, prime) : r
    }
}
