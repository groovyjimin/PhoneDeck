import DeckCore
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(hex: String) {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x3A3F4B
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#3A3F4B" }
        func b(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
    }
}

struct PageEditor: View {
    @EnvironmentObject var model: AppModel
    let pageID: UUID
    @State private var selected: UUID?
    @State private var drag: Drag?

    /// `grab` is where inside the key the pointer took hold of it.
    private struct Drag { var id: UUID, grab: CGSize, at: CGPoint }
    private static let gap: CGFloat = 12
    @State private var width: CGFloat = 400
    private var columns: Int { model.config.columns }
    /// Same columns as the phone; keys shrink when many of them have to fit.
    private var side: CGFloat {
        min(KeyFace.side, max(28, (width - 56 - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)))
    }

    private var page: DeckPage { model.config.pages.first { $0.id == pageID } ?? DeckPage(id: pageID, name: "") }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TextField("페이지 이름", text: name).textFieldStyle(.plain).font(.title2.bold())
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: Self.gap), count: columns),
                              alignment: .leading, spacing: Self.gap) {
                        ForEach(page.buttons) { b in
                            KeyFace(button: b, selected: selected == b.id, showTitle: model.config.showTitles)
                                .scaleEffect(side / KeyFace.side).frame(width: side, height: side).contentShape(Rectangle())
                                .scaleEffect(drag?.id == b.id ? 1.06 : 1)
                                .shadow(radius: drag?.id == b.id ? 10 : 0)
                                .offset(dragOffset(b.id))
                                .zIndex(drag?.id == b.id ? 1 : 0)
                                .onTapGesture { selected = b.id }
                                .gesture(reorder(b.id))
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { selected = b.id }
                                .contextMenu {
                                    shiftButtons(b.id)
                                    Divider()
                                    Button("버튼 삭제", role: .destructive) { remove(b.id) }
                                }
                        }
                        Button { selected = model.addButton(to: pageID) } label: {
                            Image(systemName: "plus").font(.title2).frame(width: side, height: side)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: side * 0.16))
                        }.buttonStyle(.plain).accessibilityLabel("버튼 추가")
                    }
                    .coordinateSpace(.named("grid"))
                    Text("끌어서 순서를 바꿀 수 있어요. 휴대폰에는 앞에서부터 \(columns * model.config.rows)개씩 \(columns)×\(model.config.rows)로 보여요. 칸 수는 \"꾸미기\"에서 바꿔요.")
                        .font(.callout).foregroundStyle(.secondary)
                }.padding(28)
            }.frame(maxWidth: .infinity)
            .background { GeometryReader { g in Color.clear.onChange(of: g.size.width, initial: true) { width = $1 } } }
            Divider()
            Group {
                if let id = selected, let button = binding(id) {
                    ButtonForm(button: button, order: { shiftButtons(id) }) { remove(id) }.id(id)
                } else {
                    Text("편집할 버튼을 고르세요").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(width: 300)
        }
        .navigationTitle(page.name)
        .onAppear { model.loadShortcuts() }
    }

    private func origin(_ id: UUID) -> CGPoint {
        let i = page.buttons.firstIndex { $0.id == id } ?? 0, step = side + Self.gap
        return CGPoint(x: CGFloat(i % columns) * step, y: CGFloat(i / columns) * step)
    }

    private func dragOffset(_ id: UUID) -> CGSize {
        guard let drag, drag.id == id else { return .zero }
        let o = origin(id)
        return CGSize(width: drag.at.x - drag.grab.width - o.x, height: drag.at.y - drag.grab.height - o.y)
    }

    /// The other keys make room while the pointer is still down.
    private func reorder(_ id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("grid"))
            .onChanged { g in
                if drag?.id != id {
                    let o = origin(id)
                    selected = id
                    drag = Drag(id: id, grab: CGSize(width: g.startLocation.x - o.x, height: g.startLocation.y - o.y), at: g.location)
                }
                drag?.at = g.location
                let step = side + Self.gap
                let column = min(max(Int(g.location.x / step), 0), columns - 1), row = max(Int(g.location.y / step), 0)
                guard !page.buttons.isEmpty else { return }
                let target = page.buttons[min(row * columns + column, page.buttons.count - 1)].id
                if target != id { withAnimation(.snappy) { model.move(id, onto: target, in: pageID) } }
            }
            .onEnded { _ in withAnimation(.snappy) { drag = nil } }
    }

    @ViewBuilder private func shiftButtons(_ id: UUID) -> some View {
        Button("앞으로") { withAnimation { model.shift(id, by: -1, in: pageID) } }.disabled(!page.canShift(id, by: -1))
        Button("뒤로") { withAnimation { model.shift(id, by: 1, in: pageID) } }.disabled(!page.canShift(id, by: 1))
    }

    private func remove(_ id: UUID) {
        if selected == id { selected = nil }
        model.removeButton(id)
    }

    private var name: Binding<String> {
        Binding(get: { page.name }, set: { new in
            if let i = model.config.pages.firstIndex(where: { $0.id == pageID }) { model.config.pages[i].name = new }
        })
    }

    /// Looks the button up by id on every access, so a deletion or reorder cannot hit a stale index.
    private func binding(_ id: UUID) -> Binding<DeckButton>? {
        guard let current = page.buttons.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { model.config.button(id: id) ?? current }, set: { new in
            guard let p = model.config.pages.firstIndex(where: { $0.id == pageID }),
                  let i = model.config.pages[p].buttons.firstIndex(where: { $0.id == id }) else { return }
            model.config.pages[p].buttons[i] = new
        })
    }
}

struct KeyFace: View {
    let button: DeckButton
    let selected: Bool
    let showTitle: Bool
    static let side: CGFloat = 104

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            icon.scaleEffect(showTitle ? 1 : 1.25)
            Spacer(minLength: 0)
            if showTitle { Text(button.title).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center) }
        }
        .foregroundStyle(HexColor.isLight(button.color) ? .black : .white).padding(8).frame(width: Self.side, height: Self.side)
        .background(Color(hex: button.color), in: RoundedRectangle(cornerRadius: 17))
        .overlay { if selected { RoundedRectangle(cornerRadius: 20).stroke(Color.accentColor, lineWidth: 3).padding(-4) } }
        .contentShape(Rectangle())
        .accessibilityLabel(button.title)
    }

    @ViewBuilder private var icon: some View {
        switch button.icon {
        case .symbol(let s): Image(systemName: s).font(.system(size: 30))
        case .emoji(let e): Text(e).font(.system(size: 32))
        case .app(let path): Image(nsImage: IconRenderer.appIcon(path)).resizable().frame(width: 46, height: 46)
        case .drawing(let svg, let multicolor): DrawingView(svg: svg, multicolor: multicolor).frame(width: 42, height: 42)
        }
    }
}

private struct ButtonForm<Order: View>: View {
    @EnvironmentObject var model: AppModel
    @Binding var button: DeckButton
    @ViewBuilder let order: () -> Order
    let onDelete: () -> Void
    @State private var pickingIcon = false

    private enum Kind: String, CaseIterable { case none = "없음", app = "앱 실행", key = "단축키", url = "웹사이트", media = "시스템", shortcut = "단축어" }

    private var kind: Binding<Kind> {
        Binding(get: {
            switch button.action {
            case .none: .none
            case .launchApp: .app
            case .hotkey: .key
            case .openURL: .url
            case .media: .media
            case .shortcut: .shortcut
            }
        }, set: { new in
            guard new != self.kind.wrappedValue else { return }
            button.action = switch new {
            case .none: .none
            case .app: .launchApp(path: "")
            case .key: .hotkey(KeyCombo(keyCode: 8, command: true))
            case .url: .openURL("")
            case .media: .media(.playPause)
            case .shortcut: .shortcut(name: model.shortcuts.first ?? "")
            }
        })
    }

    var body: some View {
        Form {
            SwiftUI.Section("모양") {
                TextField("이름", text: $button.title)
                LabeledContent("아이콘") {
                    Button("고르기…") { pickingIcon = true }.popover(isPresented: $pickingIcon) { IconPicker(icon: $button.icon) }
                }
                ColorPicker("색", selection: Binding(get: { Color(hex: button.color) }, set: { button.color = $0.hex }),
                            supportsOpacity: false)
                HexField(color: $button.color)
                LabeledContent("순서") { HStack { order() } }
            }
            SwiftUI.Section("누르면") {
                Picker("동작", selection: kind) { ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) } }
                detail
            }
            SwiftUI.Section {
                Button("맥에서 실행해 보기") { model.test(button) }.disabled(button.action == .none)
                Button("버튼 삭제", role: .destructive, action: onDelete)
            }
        }.formStyle(.grouped)
    }

    @ViewBuilder private var detail: some View {
        switch button.action {
        case .none: EmptyView()
        case .launchApp(let path):
            LabeledContent("앱") {
                Button(path.isEmpty ? "고르기…" : FileManager.default.displayName(atPath: path)) { chooseApp() }
            }
        case .hotkey(let combo): HotkeyFields(combo: Binding(get: { combo }, set: { button.action = .hotkey($0) }))
        case .openURL(let url):
            TextField("주소", text: Binding(get: { url }, set: { button.action = .openURL($0) }), prompt: Text("youtube.com"))
        case .media(let key):
            Picker("기능", selection: Binding(get: { key }, set: { button.action = .media($0) })) {
                ForEach(MediaKey.allCases, id: \.self) { Text($0.title) }
            }
        case .shortcut(let name):
            Picker("단축어", selection: Binding(get: { name }, set: { button.action = .shortcut(name: $0) })) {
                if !model.shortcuts.contains(name) { Text(name.isEmpty ? "선택 안 함" : name).tag(name) }
                ForEach(model.shortcuts, id: \.self) { Text($0).tag($0) }
            }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "선택"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        button.action = .launchApp(path: url.path)
        button.icon = .app(path: url.path)
        if button.title == "새 버튼" { button.title = FileManager.default.displayName(atPath: url.path) }
    }
}

/// Applies the colour as soon as the text is a valid HEX code. Leaving the field with
/// anything else puts the current colour back.
private struct HexField: View {
    @Binding var color: String
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("HEX", text: $draft, prompt: Text("#3A3F4B"))
            .font(.body.monospaced()).focused($focused)
            .foregroundStyle(HexColor.normalize(draft) == nil ? .red : .primary)
            .onAppear { draft = color }
            .onChange(of: draft) { _, new in
                if let hex = HexColor.normalize(new), hex != color { color = hex }
            }
            .onChange(of: color) { _, new in if HexColor.normalize(draft) != new { draft = new } }
            .onChange(of: focused) { _, now in
                guard now else { draft = color; return }
                // Everything is selected, so a copied code can be pasted straight away.
                DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil) }
            }
            .onSubmit { draft = color }
    }
}

extension MediaKey {
    var title: String {
        switch self {
        case .playPause: "재생/정지"
        case .next: "다음 곡"
        case .previous: "이전 곡"
        case .volumeUp: "소리 키우기"
        case .volumeDown: "소리 줄이기"
        case .brightnessUp: "화면 밝게"
        case .brightnessDown: "화면 어둡게"
        case .mute: "음소거"
        case .missionControl: "Mission Control"
        case .previousScreen: "이전 화면"
        case .nextScreen: "다음 화면"
        }
    }
}

/// Recording covers most combinations. macOS keeps some, such as ⌘Space, to itself,
/// so the parts can also be set by hand.
private struct HotkeyFields: View {
    @Binding var combo: KeyCombo
    @State private var monitor: Any?

    var body: some View {
        LabeledContent("단축키") {
            Button(monitor == nil ? combo.label : "키를 누르세요…") { monitor == nil ? record() : stop() }
        }
        HStack {
            Toggle("⌃", isOn: $combo.control)
            Toggle("⌥", isOn: $combo.option)
            Toggle("⇧", isOn: $combo.shift)
            Toggle("⌘", isOn: $combo.command)
        }.toggleStyle(.button)
        Picker("키", selection: $combo.keyCode) {
            if KeyNames.name(for: combo.keyCode) == nil { Text("키 \(combo.keyCode)").tag(combo.keyCode) }
            ForEach(KeyNames.all, id: \.code) { Text($0.name).tag($0.code) }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let f = event.modifierFlags
            combo = KeyCombo(keyCode: event.keyCode, command: f.contains(.command), shift: f.contains(.shift),
                             option: f.contains(.option), control: f.contains(.control))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

