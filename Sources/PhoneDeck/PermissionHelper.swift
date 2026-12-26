import AppKit
import DeckCore
import SwiftUI

typealias Permission = Need
extension Need {
    var title: String { self == .control ? "손쉬운 사용" : "화면 기록" }
    var service: String { self == .control ? "Accessibility" : "ScreenCapture" }
    var settingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(service)")!
    }
    @MainActor var granted: Bool { self == .control ? AXIsProcessTrusted() : CGPreflightScreenCaptureAccess() }
}

/// Opens the right System Settings list and floats a small guide above it.
@MainActor
enum PermissionHelper {
    private static var panel: NSPanel?
    private static var timer: Timer?

    static func ask(_ permission: Permission) {
        Task {
            await forgetOlderBuild(permission)
            // Asking is what puts PhoneDeck in the list.
            if permission == .control {
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            } else {
                _ = CGRequestScreenCaptureAccess()
            }
            NSWorkspace.shared.open(permission.settingsURL)
            show(permission)
        }
    }

    /// The app has no signing certificate, so macOS ties a permission to one exact build. After an
    /// update the old entry still looks switched on but does nothing. Clear it, once per build, and
    /// only for this app.
    private static func forgetOlderBuild(_ permission: Permission) async {
        guard let id = Bundle.main.bundleIdentifier, let binary = Bundle.main.executableURL,
              let date = try? binary.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return }
        let key = "permissionBuild." + permission.rawValue, build = String(date.timeIntervalSince1970)
        guard UserDefaults.standard.string(forKey: key) != build else { return }
        UserDefaults.standard.set(build, forKey: key)
        let service = permission.service
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = ["reset", service, id]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil { p.waitUntilExit() }
        }.value
    }

    static func show(_ permission: Permission) {
        close()
        let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
                        backing: .buffered, defer: false)
        p.title = "PhoneDeck 권한"
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSHostingView(rootView: GuideView(permission: permission))
        p.setContentSize(view.fittingSize)
        p.contentView = view
        if let area = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: area.midX - p.frame.width / 2, y: area.minY + 24))
        }
        p.orderFrontRegardless()
        panel = p
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { if permission.granted { close() } }
        }
    }

    static func close() {
        timer?.invalidate()
        timer = nil
        panel?.close()
        panel = nil
    }

    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait for this process to end; opening too early fails.
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; sleep 1; open \"$2\"", "sh",
                       String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do { try p.run() } catch { return }
        NSApp.terminate(nil)
    }
}

private struct GuideView: View {
    let permission: Permission

    var body: some View {
        HStack(spacing: 18) {
            VStack(spacing: 4) {
                DraggableAppIcon().frame(width: 72, height: 72)
                Text("끌어서 추가").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("'\(permission.title)' 목록에서 PhoneDeck을 켜세요").font(.headline)
                Text("목록에 없으면 왼쪽 아이콘을 그 목록으로 끌어다 놓으세요.")
                    .foregroundStyle(.secondary)
                if permission == .capture {
                    HStack {
                        Text("켠 다음에는").foregroundStyle(.secondary)
                        Button("PhoneDeck 다시 켜기") { PermissionHelper.relaunch() }
                    }
                } else {
                    Text("켜면 이 창은 저절로 닫혀요.").foregroundStyle(.secondary)
                }
            }
        }
        .padding(18).fixedSize()
    }
}

/// Drags the app bundle itself, as if from Finder.
private struct DraggableAppIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> IconView { IconView() }
    func updateNSView(_ view: IconView, context: Context) {}

    final class IconView: NSView, NSDraggingSource {
        private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        override func draw(_ dirtyRect: NSRect) { icon.draw(in: bounds) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func accessibilityLabel() -> String? { "PhoneDeck 앱 아이콘" }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .link, .generic]
        }
    }
}
