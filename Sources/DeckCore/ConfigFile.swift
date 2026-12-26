import Foundation

public struct ConfigFile {
    public let url: URL
    public init(directory: URL) { url = directory.appendingPathComponent("config.json") }

    /// `backup` is set when an unreadable file was moved aside instead of being overwritten.
    public func load() throws -> (config: DeckConfig, backup: URL?) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            let fresh = DeckConfig.starter()
            try save(fresh)
            return (fresh, nil)
        }
        let data = try Data(contentsOf: url)
        if let config = try? JSONDecoder().decode(DeckConfig.self, from: data), config.token.count >= 32 {
            return (config, nil)
        }
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("config-broken-\(Int(Date().timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: url, to: backup)
        let fresh = DeckConfig.starter()
        try save(fresh)
        return (fresh, backup)
    }

    public func save(_ config: DeckConfig) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
        // The file holds the pairing key.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
