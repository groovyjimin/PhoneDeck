import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.activate(ignoringOtherApps: true) }
    /// Set by the menu bar item, the only view that exists while the window is closed.
    static var openMainWindow: (() -> Void)?
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.openMainWindow?()
        return false
    }
    /// The deck keeps working from the menu bar after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct PhoneDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var updater = Updater()

    var body: some Scene {
        Window("PhoneDeck", id: "main") {
            MainView().environmentObject(model).environmentObject(updater).frame(minWidth: 860, minHeight: 560)
                .onAppear { updater.beforeRestart = { model.flush() } }
        }
        .defaultSize(width: 980, height: 660)

        MenuBarExtra {
            MenuContent().environmentObject(model).environmentObject(updater)
        } label: {
            MenuIcon(connected: model.phones > 0)
        }
    }
}

private struct MenuContent: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: Updater

    var body: some View {
        Text(model.phones > 0 ? "휴대폰 \(model.phones)대 연결됨" : "연결된 휴대폰 없음")
        if model.watching > 0 { Text("맥 화면을 보내는 중") }
        Divider()
        if let newest = updater.newest {
            Button("새 버전으로 업데이트 (\(newest.description))") { AppDelegate.openMainWindow?(); updater.install() }.disabled(updater.busy)
        }
        Button("PhoneDeck 열기…") { AppDelegate.openMainWindow?() }
        Button("PhoneDeck 종료") { NSApp.terminate(nil) }
    }
}

private struct MenuIcon: View {
    let connected: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: connected ? "square.grid.3x3.fill" : "square.grid.3x3")
            .accessibilityLabel("PhoneDeck")
            .onAppear {
                AppDelegate.openMainWindow = {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
    }
}
