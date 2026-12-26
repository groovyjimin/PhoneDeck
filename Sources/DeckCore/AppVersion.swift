import Foundation

/// Three numbers, such as 1.4.0. Anything else is not a version PhoneDeck was released as.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]
    public var description: String { parts.map(String.init).joined(separator: ".") }

    public init?(_ text: String) {
        let found = text.split(separator: ".", omittingEmptySubsequences: false)
        guard found.count == 3, found.allSatisfy({ (1...6).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        parts = found.compactMap { Int($0) }
    }

    /// GitHub answers ".../releases/latest" by leading to ".../releases/tag/v1.4.0".
    public init?(releasePage url: URL) {
        let path = url.pathComponents
        guard path.suffix(3).dropLast() == ["releases", "tag"], let tag = path.last, tag.hasPrefix("v") else { return nil }
        self.init(String(tag.dropFirst()))
    }

    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}
