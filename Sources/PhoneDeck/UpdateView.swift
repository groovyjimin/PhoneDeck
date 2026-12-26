import SwiftUI

struct UpdateView: View {
    @EnvironmentObject var updater: Updater

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.title2.bold())
                Text("지금 쓰는 버전: \(updater.current)").foregroundStyle(.secondary)
                if case .downloading(let done) = updater.state {
                    ProgressView(value: done) { Text("내려받는 중") }.frame(maxWidth: 320)
                } else if updater.state == .installing {
                    ProgressView { Text("설치하는 중이에요. 곧 PhoneDeck이 다시 켜져요.") }
                }
                if let problem = updater.problem {
                    Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if updater.newest != nil {
                    Text("누르면 내려받아 설치하고 PhoneDeck을 다시 켜요. 버튼 설정, 권한, 휴대폰 연결은 그대로예요.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("업데이트") { updater.install() }.buttonStyle(.borderedProminent).disabled(updater.busy)
                } else {
                    Button(updater.state == .checking ? "확인하는 중…" : "지금 확인") { updater.check() }.disabled(updater.busy)
                }
                Divider().padding(.vertical, 6)
                Toggle(isOn: $updater.automatic) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("새 버전 자동으로 확인하기")
                        Text("PhoneDeck을 켤 때와 하루에 한 번 GitHub에 접속해요. 버튼 설정이나 연결 정보는 보내지 않아요.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch)
            }
            .padding(32).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }.navigationTitle("업데이트")
    }

    private var title: String {
        if let newest = updater.newest { return "새 버전이 있어요 (\(newest.description))" }
        return updater.state == .latest ? "최신 버전이에요" : "업데이트"
    }
}

/// Shown above every other section while there is something newer.
struct UpdateBanner: View {
    @EnvironmentObject var updater: Updater
    let open: () -> Void

    var body: some View {
        if let newest = updater.newest {
            HStack {
                Label("새 버전이 있어요 (\(newest.description))", systemImage: "arrow.down.circle.fill")
                Spacer()
                Button("업데이트") { open(); updater.install() }.disabled(updater.busy)
            }
            .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}
