import AppKit
import CoreAudio

/// What is playing on the Mac, and stopping just one of it or letting it play again.
///
/// macOS has no call for "pause that app": a pause sent to one app goes to whichever played last. So each kind of app is
/// asked in its own way, through the scripting it offers: browsers for each tab, players for what they play.
actor NowPlaying {
    enum State: String, Sendable {
        case ok
        /// Paused from the phone, so it can be played again from there.
        case paused
        /// macOS has not allowed PhoneDeck to control the app yet.
        case allow
        /// The browser does not let other apps into its pages until its own menu item is switched on.
        case script
        /// The app offers no way to pause it from outside.
        case no
    }
    struct Item: Sendable {
        let id = UUID()
        var app: String, title: String, state: State, icon: String?
        fileprivate var target: Target
        init(app: App, title: String, state: State, key: [String] = []) {
            self.app = app.name; self.title = title; self.state = state; icon = app.icon; target = Target(app: app, key: key)
        }
    }
    struct App: Sendable { var bundle: String, name: String, pid: pid_t, kind: Kind, icon: String? }
    enum Kind: String, Sendable { case chromium, safari, player, quicktime, other }
    fileprivate struct Target: Sendable { var app: App, key: [String] }

    /// Phones can only name things from the last lists, never an app or a page of their own choosing.
    private var known: [UUID: Item] = [:]
    /// What the phone paused. It stays in the list for as long as it is there to be played again.
    private var stopped: [UUID: Item] = [:]

    func list() async -> [Item] {
        var items: [Item] = []
        await withTaskGroup(of: [Item].self) { group in
            for app in await Self.audible() { group.addTask { await Self.items(of: app) } }
            for await found in group { items += found }
        }
        let held = await withTaskGroup(of: (Item, Int?).self) { group in
            for item in stopped.values {
                group.addTask {
                    guard await Self.permission(item.target.app, ask: false) == noErr else { return (item, 0) }
                    guard case .done(let out) = await Self.script(item.target.app, "held", item.target.key) else { return (item, nil) }
                    return (item, out.first?["n"] as? Int ?? 0)
                }
            }
            var still: [Item] = []
            for await (item, count) in group {
                if count == 0 { stopped[item.id] = nil } else if count != nil { still.append(item) }
            }
            return still
        }
        // A browser still counts as making sound for a moment after its tab was paused.
        items.removeAll { i in i.state == .no && held.contains { $0.target.app.pid == i.target.app.pid } }
        items += held
        items.sort { ($0.app, $0.title) < ($1.app, $1.title) }
        if known.count > 200 { known = stopped }
        for i in items { known[i.id] = i }
        return items
    }

    /// Returns false when it asked for a permission instead, which may be granted by now.
    func set(_ id: UUID, playing: Bool) async throws -> Bool {
        guard var item = known[id] else { throw ActionError("목록이 바뀌었어요. 다시 열어 주세요") }
        let app = item.target.app
        switch item.state {
        case .no: throw ActionError("이 앱은 따로 멈출 수 없어요")
        case .script: throw ActionError(app.kind == .safari
            ? "Safari 설정 → 개발자용에서 'Apple Events의 JavaScript 허용'을 켜세요"
            : "맥의 \(app.name) 메뉴에서 보기 → 개발자 정보 → 'Apple Events의 자바스크립트 허용'을 켜세요")
        case .allow:
            if await Self.permission(app, ask: true) == noErr { return false }
            await MainActor.run { _ = NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) }
            throw ActionError("맥의 '자동화' 설정에서 PhoneDeck 아래의 \(app.name)을 켜세요")
        case .ok, .paused:
            let sorry = ActionError(playing ? "다시 재생하지 못했어요. 맥에서 직접 재생해 주세요" : "멈추지 못했어요. 이미 끝났을 수 있어요")
            // A script would open an app that was quit since the list was made.
            guard await Self.permission(app, ask: false) == noErr else { throw sorry }
            guard case .done(let out) = await Self.script(app, playing ? "play" : "pause", item.target.key), out.first?["n"] as? Int ?? 0 > 0
            else { throw sorry }
            item.state = playing ? .ok : .paused
            known[id] = item
            stopped[id] = playing ? nil : item
            return true
        }
    }

    // MARK: Who is making sound

    private static func audible() async -> [App] {
        guard #available(macOS 14.2, *) else { return [] }
        var pids: [pid_t] = []
        for process in objects() where number(process, kAudioProcessPropertyIsRunningOutput) == 1 {
            let pid = responsible(pid_t(bitPattern: number(process, kAudioProcessPropertyPID)))
            if pid > 0, pid != getpid(), !pids.contains(pid) { pids.append(pid) }
        }
        let list = pids
        return await MainActor.run {
            list.compactMap { pid in
                guard let app = NSRunningApplication(processIdentifier: pid), let bundle = app.bundleIdentifier,
                      let url = app.bundleURL, url.pathExtension == "app", !url.path.hasPrefix("/System/Library/") else { return nil }
                return App(bundle: bundle, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, pid: pid,
                           kind: kind(bundle, url), icon: app.icon.flatMap(picture))
            }
        }
    }

    private static func kind(_ bundle: String, _ url: URL) -> Kind {
        switch bundle {
        case "com.apple.Safari": return .safari
        case "com.apple.Music", "com.apple.TV", "com.spotify.client": return .player
        case "com.apple.QuickTimePlayerX": return .quicktime
        default:
            // Chrome and the browsers made from it describe the same command in this file.
            guard let name = Bundle(url: url)?.object(forInfoDictionaryKey: "OSAScriptingDefinition") as? String,
                  let text = try? String(contentsOf: url.appending(path: "Contents/Resources/\(name)"), encoding: .utf8) else { return .other }
            return text.contains("CrSuExJa") ? .chromium : .other
        }
    }

    @MainActor private static func picture(_ icon: NSImage) -> String? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: 96, height: 96))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]).map { "data:image/png;base64," + $0.base64EncodedString() }
    }

    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    @available(macOS 14.2, *)
    private static func objects() -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
    private static func number(_ object: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32 {
        var a = address(s), size = UInt32(4), value: UInt32 = 0
        return AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr ? value : 0
    }

    /// Browsers play sound in a helper process; this finds the app it belongs to.
    private static func responsible(_ pid: pid_t) -> pid_t {
        typealias Ask = @convention(c) (pid_t) -> pid_t
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return pid }
        let owner = unsafeBitCast(f, to: Ask.self)(pid)
        return owner > 0 ? owner : pid
    }

    // MARK: Asking an app

    private static func items(of app: App) async -> [Item] {
        guard app.kind != .other else { return [Item(app: app, title: "", state: .no)] }
        switch await permission(app, ask: false) {
        case noErr: break
        case OSStatus(procNotFound): return []
        default: return [Item(app: app, title: "", state: .allow)]
        }
        switch await script(app, "list", []) {
        case .done(let found):
            let list = found.compactMap { f -> Item? in
                guard let title = f["title"] as? String, let key = f["key"] as? [String] else { return nil }
                return Item(app: app, title: String(title.prefix(200)), state: .ok, key: key)
            }
            // Sound goes on for a moment after a pause, so a player that says it is not playing is right.
            // A browser can be playing in a place its pages do not show, such as a page inside a page.
            return list.isEmpty && app.kind != .player && app.kind != .quicktime ? [Item(app: app, title: "", state: .no)] : list
        case .off: return [Item(app: app, title: "", state: .script)]
        case .failed: return [Item(app: app, title: "", state: .no)]
        }
    }

    /// Asking shows the macOS question and waits for the answer.
    private static func permission(_ app: App, ask: Bool) async -> OSStatus {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(processIdentifier: app.pid)
                done.resume(returning: AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask))
            }
        }
    }

    private enum Answer: @unchecked Sendable { case done([[String: Any]]), off, failed }

    /// The app, the page and the command travel as arguments; nothing is ever pasted into the script.
    private static func script(_ app: App, _ command: String, _ key: [String]) async -> Answer {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-l", "JavaScript", "-e", source, app.bundle, app.kind.rawValue, command] + key
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return done.resume(returning: .failed) }
                // A page that hangs must not keep the phone waiting.
                let limit = DispatchWorkItem { p.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: limit)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                limit.cancel()
                guard p.terminationStatus == 0, let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return done.resume(returning: .failed) }
                if answer["off"] as? Bool == true { return done.resume(returning: .off) }
                done.resume(returning: (answer["items"] as? [[String: Any]]).map { .done($0) } ?? .failed)
            }
        }
    }

    private static let source = #"""
    function run([bundle, kind, command, ...key]) {
      const app = Application(bundle), items = [];
      // Runs inside a web page. Silent clips that start by themselves do not count.
      // What was paused is remembered in the page itself, so only that plays again and not every clip there.
      const page = what => `(() => { const all = d => [...d.querySelectorAll('video,audio'), ...[...d.querySelectorAll('iframe')].flatMap(f => { try { return f.contentDocument ? all(f.contentDocument) : []; } catch (e) { return []; } })];
        const held = (window.phoneDeckHeld || []).filter(m => m.isConnected);
        if (${what === 'play'}) { held.forEach(m => { const p = m.play(); if (p) p.catch(() => {}); }); return String(held.length); }
        if (${what === 'held'}) return String(held.filter(m => m.paused && !m.ended).length);
        if (${what === 'check'}) return String(held.filter(m => !m.paused).length);
        const on = all(document).filter(m => !m.paused && !m.ended && !m.muted && m.volume > 0 && m.readyState > 2); if (${what === 'pause'} && on.length) { on.forEach(m => m.pause()); window.phoneDeckHeld = on; } return String(on.length); })()`;
      const isOff = e => /AppleScript|Apple Events|JavaScript|자바스크립트/i.test(e.message || '');
      let asked = 0, refused = 0;
      if (kind === 'chromium' || kind === 'safari') {
        const safari = kind === 'safari';
        const ask = (tab, what) => { asked++; try { return Number(safari ? app.doJavaScript(page(what), {in: tab}) : tab.execute({javascript: page(what)})) || 0; } catch (e) { if (isOff(e)) refused++; return 0; } };
        for (const w of app.windows()) {
          let tabs = []; try { tabs = w.tabs(); } catch (e) { continue; }
          const secret = !safari && (() => { try { return w.mode() === 'incognito'; } catch (e) { return false; } })();
          for (const t of tabs) {
            let id; try { id = safari ? String(t.url()) : String(t.id()); } catch (e) { continue; }
            if (command !== 'list') {
              if (id !== key[0]) continue;
              let n = ask(t, command);
              // A page may refuse to start sound by itself; that shows only a moment later.
              if (n && command === 'play') { delay(0.5); n = ask(t, 'check'); }
              if (n) items.push({n});
              continue;
            }
            if (ask(t, 'list')) items.push({title: secret ? '시크릿 탭' : String(t.name() || ''), key: [id]});
            if (refused) return JSON.stringify({off: true});
          }
        }
      } else if (kind === 'quicktime') {
        for (const d of app.documents()) { const name = String(d.name()), on = d.playing();
          if (command === 'list') { if (on) items.push({title: name, key: [name]}); continue; }
          if (name !== key[0]) continue;
          if (command === 'play') { if (!on) d.play(); items.push({n: 1}); }
          else if (on === (command === 'pause')) { if (on) d.pause(); items.push({n: 1}); } }
      } else {
        const state = app.playerState();
        if (command === 'play') { if (state !== 'playing') app.play(); items.push({n: 1}); }
        else if (command === 'held') { if (state === 'paused') items.push({n: 1}); }
        else if (state !== 'playing') {}
        else if (command === 'pause') { app.pause(); items.push({n: 1}); }
        else { let title = ''; try { title = [app.currentTrack.name(), app.currentTrack.artist()].filter(Boolean).join(' – '); } catch (e) {} items.push({title, key: []}); }
      }
      return JSON.stringify({items});
    }
    """#
}
