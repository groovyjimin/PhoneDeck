import DeckCore
import SwiftUI

struct DrawingView: View {
    let svg: String, multicolor: Bool
    var body: some View {
        if let image = IconRenderer.drawing(svg) {
            Image(nsImage: image).renderingMode(multicolor ? .original : .template).resizable().scaledToFit()
        }
    }
}

struct IconPicker: View {
    @Binding var icon: DeckIcon
    @AppStorage("iconSet") private var setID = "system"
    @AppStorage("iconStyle") private var style = "bold"
    @State private var query = ""
    @State private var emoji = ""
    @State private var library: IconLibrary?
    @State private var failed = false
    @State private var results: [LibraryIcon] = []

    /// Kept after the first use, so the picker opens at once the next time.
    @MainActor private static var loaded: IconLibrary?
    private static let names = ["solar": "Solar", "withicons-sticker": "스티커", "pixelarticons": "픽셀", "vadivam": "Vadivam"]
    private static let styleNames = ["linear": "선", "line-duotone": "두 톤 선", "broken": "끊긴 선", "outline": "윤곽",
                                     "bold": "채움", "bold-duotone": "두 톤 채움", "regular": "기본", "sharp": "각진", "solid": "채움"]

    private static let symbols = [
        "star.fill", "heart.fill", "bolt.fill", "flame.fill", "house.fill", "gearshape.fill",
        "play.fill", "pause.fill", "playpause.fill", "stop.fill", "backward.fill", "forward.fill",
        "speaker.wave.2.fill", "speaker.plus.fill", "speaker.minus.fill", "speaker.slash.fill", "mic.fill", "mic.slash.fill",
        "video.fill", "video.slash.fill", "camera.fill", "camera.viewfinder", "record.circle", "music.note",
        "doc.fill", "doc.on.doc.fill", "doc.on.clipboard.fill", "folder.fill", "trash.fill", "scissors",
        "globe", "link", "magnifyingglass", "envelope.fill", "message.fill", "phone.fill",
        "calendar", "clock.fill", "checkmark.circle.fill", "xmark.circle.fill", "arrow.uturn.backward", "arrow.uturn.forward",
        "terminal.fill", "chevron.left.forwardslash.chevron.right", "hammer.fill", "keyboard.fill", "display", "macwindow",
        "lock.fill", "moon.fill", "sun.max.fill", "lightbulb.fill", "gamecontroller.fill", "paintbrush.fill",
    ]

    private var current: IconSet? { library?.sets.first { $0.id == setID } }
    private var activeStyle: String { current.map { $0.styles.contains(style) ? style : $0.styles[0] } ?? "" }
    private struct Request: Equatable { var set: String, style: String, query: String, ready: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("종류", selection: $setID) {
                Text("기본").tag("system")
                ForEach(["solar", "withicons-sticker", "pixelarticons", "vadivam"], id: \.self) { Text(Self.names[$0]!).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if setID != "system" {
                HStack {
                    TextField("검색", text: $query, prompt: Text("검색: 음악, 카메라, home…")).textFieldStyle(.roundedBorder)
                    if let current, current.styles.count > 1 {
                        Picker("스타일", selection: Binding(get: { activeStyle }, set: { style = $0 })) {
                            ForEach(current.styles, id: \.self) { Text(Self.styleNames[$0] ?? $0) }
                        }.labelsHidden().fixedSize()
                    }
                }
            }
            grid.frame(height: 300)
            TextField("이모지", text: $emoji, prompt: Text("이모지 붙여넣기 😀")).textFieldStyle(.roundedBorder)
                .onChange(of: emoji) { _, new in if let last = new.last { icon = .emoji(String(last)) } }
            if setID != "system" {
                HStack(spacing: 4) {
                    Text("Solar © 480 Design (CC BY 4.0, 수정됨) 외")
                    Button("라이선스 보기") {
                        if let url = Bundle.main.url(forResource: "LICENSE-ICONS", withExtension: "md") {
                            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                                    configuration: NSWorkspace.OpenConfiguration())
                        }
                    }.buttonStyle(.link)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(width: 360)
        .task(id: setID) { if setID != "system" { await load() } }
        .task(id: Request(set: setID, style: activeStyle, query: query, ready: library != nil)) {
            guard let set = current else { return }
            let style = activeStyle, query = query
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
            if Task.isCancelled { return }
            let found = await Task.detached { set.search(query, style: style) }.value
            if !Task.isCancelled { results = found }
        }
    }

    @ViewBuilder private var grid: some View {
        if setID == "system" {
            cells(Self.symbols, id: \.self) { s in
                cell(.symbol(s), label: s) { Image(systemName: s).font(.title2) }
            }
        } else if failed {
            Text("아이콘을 불러오지 못했어요").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let current {
            if results.isEmpty, !query.isEmpty {
                Text("맞는 아이콘이 없어요. 영어 단어로도 찾아 보세요.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                cells(results, id: \.name) { item in
                    cell(.drawing(svg: item.svg, multicolor: current.multicolor), label: item.name) {
                        DrawingView(svg: item.svg, multicolor: current.multicolor).frame(width: 28, height: 28)
                    }
                }.id(setID + activeStyle + query)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cells<T, ID: Hashable, V: View>(_ items: [T], id: KeyPath<T, ID>, @ViewBuilder content: @escaping (T) -> V) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                ForEach(items, id: id, content: content)
            }
        }
    }

    private func cell(_ value: DeckIcon, label: String, @ViewBuilder face: () -> some View) -> some View {
        Button { icon = value } label: {
            face().frame(width: 40, height: 40)
                .background(icon == value ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func load() async {
        if let ready = Self.loaded { library = ready; return }
        guard let url = Bundle.main.url(forResource: "icons", withExtension: "json"),
              let read = await Task.detached(operation: { try? IconLibrary.load(url) }).value else { failed = true; return }
        Self.loaded = read
        library = read
    }
}
