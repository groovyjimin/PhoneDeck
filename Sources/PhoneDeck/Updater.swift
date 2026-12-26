import AppKit
import DeckCore
import Security

/// Looks for a newer release and, when asked, replaces this app with it. The new app has to be signed with the
/// same certificate as this one, so a file that someone else put in its place is never installed.
@MainActor final class Updater: ObservableObject {
    enum State: Equatable { case unknown, checking, latest, available, downloading(Double), installing }

    @Published private(set) var state = State.unknown
    @Published private(set) var newest: AppVersion?
    @Published private(set) var problem: String?
    @Published var automatic: Bool {
        didSet { UserDefaults.standard.set(automatic, forKey: "checkUpdates"); if automatic { checkIfDue() } }
    }
    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    /// Saves everything before the app is replaced.
    var beforeRestart: () -> Void = {}

    private let source = (Bundle.main.object(forInfoDictionaryKey: "UpdateSource") as? String).flatMap(URL.init(string:))
    private var lastCheck: Date?
    private var timer: Timer?

    init() {
        automatic = UserDefaults.standard.object(forKey: "checkUpdates") as? Bool ?? true
        checkIfDue()
        // Asked every hour, because a sleeping Mac does not count the hours of a longer timer.
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    var busy: Bool { switch state { case .checking, .downloading, .installing: true; default: false } }

    private func checkIfDue() {
        guard automatic, lastCheck.map({ Date.now.timeIntervalSince($0) > 23.5 * 3600 }) ?? true else { return }
        check(asked: false)
    }

    /// A check nobody asked for says nothing when it fails, for example without internet.
    func check(asked: Bool = true) {
        guard !busy, let source else { return }
        let before = state
        state = .checking
        problem = nil
        Task {
            do {
                var request = URLRequest(url: source.appending(path: "releases/latest"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.httpMethod = "HEAD"
                let (_, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200, let url = response.url, let found = AppVersion(releasePage: url) else {
                    throw ActionError("새 버전 정보를 읽지 못했어요")
                }
                lastCheck = .now
                let newer = AppVersion(current).map { found > $0 } ?? false
                newest = newer ? found : nil
                state = newer ? .available : .latest
            } catch {
                state = before
                if asked { problem = error is ActionError ? error.localizedDescription : "GitHub에 연결하지 못했어요. 인터넷을 확인하고 다시 해 주세요" }
            }
        }
    }

    func install() {
        guard state == .available, let newest, let source else { return }
        state = .downloading(0)
        problem = nil
        Task {
            do {
                let here = Bundle.main.bundleURL
                let folder = here.deletingLastPathComponent().path
                guard here.pathExtension == "app", !here.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: folder) else {
                    throw ActionError("PhoneDeck을 응용 프로그램 폴더로 옮긴 다음 다시 해 주세요")
                }
                // On the same disk as the app, so that the two can change places in one step.
                let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: here, create: true)
                defer { try? FileManager.default.removeItem(at: work) }
                let dmg = work.appending(path: "update.dmg")
                try await Download.file(source.appending(path: "releases/download/v\(newest)/PhoneDeck-\(newest).dmg"), to: dmg) { done in
                    Task { @MainActor in if case .downloading = self.state { self.state = .downloading(done) } }
                }
                state = .installing
                let new = try await Task.detached { try UpdatePackage.open(dmg, in: work, version: newest) }.value
                beforeRestart()
                guard renamex_np(new.path, here.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw ActionError("앱을 바꾸지 못했어요. 다운로드 페이지에서 직접 받아 설치해 주세요")
                }
                PermissionHelper.relaunch()
            } catch {
                state = .available
                problem = error is ActionError ? error.localizedDescription : "내려받지 못했어요. 인터넷을 확인하고 다시 해 주세요"
            }
        }
    }
}

private enum UpdatePackage {
    /// Copies the app out of the disk image and returns it only if it is genuine.
    static func open(_ dmg: URL, in work: URL, version: AppVersion) throws -> URL {
        let mount = work.appending(path: "mount"), app = work.appending(path: "PhoneDeck.app")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false)
        guard run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path) else {
            throw ActionError("내려받은 파일이 손상됐어요. 다시 해 주세요")
        }
        let copied = run("/usr/bin/ditto", mount.appending(path: "PhoneDeck.app").path, app.path)
        if !run("/usr/bin/hdiutil", "detach", "-quiet", mount.path) { _ = run("/usr/bin/hdiutil", "detach", "-quiet", "-force", mount.path) }
        guard copied else { throw ActionError("내려받은 파일이 손상됐어요. 다시 해 주세요") }

        // What is checked is the copy that will be installed, against what this running app is known by.
        var me: SecCode?, mine: SecStaticCode?, wanted: SecRequirement?, new: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &wanted) == errSecSuccess, let wanted,
              SecStaticCodeCreateWithPath(app as CFURL, [], &new) == errSecSuccess, let new,
              SecStaticCodeCheckValidity(new, flags, wanted) == errSecSuccess,
              let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
              info["CFBundleShortVersionString"] as? String == version.description
        else { throw ActionError("PhoneDeck이 만든 파일이 아니라서 설치하지 않았어요") }
        return app
    }

    private static func run(_ tool: String, _ arguments: String...) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private static let limit: Int64 = 300 << 20
    private let target: URL, progress: @Sendable (Double) -> Void
    private var done: CheckedContinuation<Void, Error>?
    private var failure: Error?

    private init(_ target: URL, _ progress: @escaping @Sendable (Double) -> Void) { self.target = target; self.progress = progress }

    static func file(_ url: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let me = Download(target, progress)
        let session = URLSession(configuration: .ephemeral, delegate: me, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { c in me.done = c; session.downloadTask(with: url).resume() }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite all: Int64) {
        if max(n, all) > Self.limit { downloadTask.cancel() } else if all > 0 { progress(Double(n) / Double(all)) }
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        do {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { throw ActionError("새 버전 파일을 찾지 못했어요. 나중에 다시 해 주세요") }
            try FileManager.default.moveItem(at: file, to: target)
        } catch { failure = error }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error ?? failure { done?.resume(throwing: error) } else { done?.resume() }
        done = nil
    }
}
