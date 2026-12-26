import CoreImage.CIFilterBuiltins
import DeckCore
import SwiftUI

enum Section: Hashable { case connect, background, update, page(UUID) }

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: Updater
    @State private var section: Section? = .connect
    @State private var doomed: DeckPage?

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("연결", systemImage: "iphone").tag(Section.connect)
                Label("꾸미기", systemImage: "paintbrush").tag(Section.background)
                Label("업데이트", systemImage: "arrow.down.circle").tag(Section.update).badge(updater.newest == nil ? 0 : 1)
                SwiftUI.Section("페이지") {
                    ForEach(model.config.pages) { page in
                        Label(page.name, systemImage: "square.grid.3x3").tag(Section.page(page.id))
                            .contextMenu { Button("페이지 삭제…", role: .destructive) { doomed = page } }
                    }
                    .onMove { model.config.pages.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { section = .page(model.addPage()) } label: { Label("페이지 추가", systemImage: "plus") }
                    .buttonStyle(.borderless).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            Group {
                switch section {
                case .page(let id) where model.config.pages.contains { $0.id == id }:
                    PageEditor(pageID: id).id(id)
                case .background: BackgroundView()
                case .update: UpdateView()
                default: ConnectView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { if section != .update { UpdateBanner { section = .update } } }
        }
        .confirmationDialog("'\(doomed?.name ?? "")' 페이지를 삭제할까요?",
                            isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button("삭제", role: .destructive) {
                if let doomed { model.config.pages.removeAll { $0.id == doomed.id } }
                doomed = nil
            }
        } message: { Text("이 페이지의 버튼도 함께 삭제되고, 되돌릴 수 없어요.") }
        .alert("PhoneDeck", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("확인") {}
        } message: { Text(model.notice ?? "") }
    }
}

struct ConnectView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("useIP") private var useIP = false
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 28) {
                    qr
                    VStack(alignment: .leading, spacing: 12) {
                        Text("휴대폰 카메라로 QR을 찍으세요").font(.title2.bold())
                        Text("휴대폰과 맥이 같은 공유기에 연결돼 있으면 돼요. 맥은 랜선이어도 괜찮아요. 아이폰은 Safari 공유 버튼, 안드로이드는 Chrome 메뉴에서 '홈 화면에 추가'를 고르세요. 다음부터는 앱처럼 열 수 있어요.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Label(model.phones > 0 ? "휴대폰 \(model.phones)대 연결됨" : "연결을 기다리는 중",
                              systemImage: model.phones > 0 ? "checkmark.circle.fill" : "circle.dotted")
                            .foregroundStyle(model.phones > 0 ? .green : .secondary)
                        Picker("주소", selection: $useIP) {
                            Text("이름 (추천)").tag(false)
                            Text("IP 주소").tag(true)
                        }.pickerStyle(.segmented).frame(maxWidth: 280)
                        Text("QR이 열리지 않으면 IP 주소로 바꿔서 다시 찍어 보세요.").font(.callout).foregroundStyle(.secondary)
                        Button("연결 초기화…") { confirmReset = true }
                    }
                }
                Divider()
                CodeView()
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    Text("맥 권한").font(.headline)
                    PermissionRow(title: "손쉬운 사용", detail: "단축키, 볼륨·재생, 터치 클릭에 필요해요.",
                                  granted: model.canControl, ask: { PermissionHelper.ask(.control) })
                    PermissionRow(title: "화면 기록", detail: "휴대폰에서 맥 화면을 볼 때 필요해요. 허용한 뒤 앱을 다시 켜세요.",
                                  granted: model.canCapture, ask: { PermissionHelper.ask(.capture) })
                    if !model.canCapture {
                        Button("PhoneDeck 다시 켜기") { PermissionHelper.relaunch() }
                    }
                }
                Text("이 QR을 가진 사람은 같은 네트워크에서 맥을 조작할 수 있어요. 화면 내용과 휴대폰으로 친 글자는 암호화되지 않으니 믿을 수 있는 Wi-Fi에서만 쓰고, 비밀번호는 맥에서 직접 입력하세요.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(32).frame(maxWidth: 720, alignment: .leading)
        }
        .navigationTitle("연결")
        .onDisappear { model.withdrawCode() }
        .confirmationDialog("연결을 초기화할까요?", isPresented: $confirmReset) {
            Button("초기화", role: .destructive) { model.resetPairing() }
        } message: { Text("연결된 휴대폰이 모두 끊기고, 새 QR을 다시 찍어야 해요.") }
    }

    @ViewBuilder private var qr: some View {
        if let text = model.pairingURL(useIP: useIP), let image = Self.qrImage(text) {
            Image(nsImage: image).interpolation(.none).resizable().frame(width: 220, height: 220)
                .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("연결용 QR 코드")
        } else {
            VStack(spacing: 12) {
                if case .failed(let why) = model.serverState {
                    Text(why).multilineTextAlignment(.center)
                    Button("다시 시도") { model.retryServer() }
                } else if case .ready = model.serverState {
                    Text("공유기에 연결되어 있지 않아요")
                } else { ProgressView() }
            }
            .padding().frame(width: 248, height: 248)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let out = filter.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: out.extent.size)
    }
}

/// For phones that cannot scan the QR code: an address and six digits to type.
private struct CodeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("숫자로 연결").font(.headline)
            if let code = model.code, let address = model.address {
                Text("1. 휴대폰의 Safari나 Chrome 주소창에 입력하세요.")
                Text(address).font(.title3.monospaced().bold()).textSelection(.enabled)
                Text("2. 휴대폰에 이 숫자를 입력하세요.")
                Text(code.code.prefix(3) + " " + code.code.suffix(3)).font(.system(size: 40, weight: .bold).monospacedDigit())
                    .accessibilityLabel(code.code.map(String.init).joined(separator: " "))
                HStack(spacing: 4) {
                    Text(timerInterval: Date.now...max(code.until, .now), countsDown: true).monospacedDigit()
                    Text("뒤에 사라져요. 한 번만 쓸 수 있어요.")
                }.font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("새 숫자 받기") { model.offerCode() }
                    Button("그만두기") { model.withdrawCode() }
                }
            } else {
                Text("QR을 찍기 어려우면 휴대폰에 주소와 숫자 6자리를 입력해서 연결할 수 있어요.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("숫자로 연결") { model.offerCode() }.disabled(model.address == nil)
            }
        }
    }
}

private struct PermissionRow: View {
    let title: String, detail: String, granted: Bool, ask: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? .green : .orange).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted { Text("허용됨").foregroundStyle(.secondary) } else { Button("허용하기…", action: ask) }
        }
    }
}
