import DeckCore
import SwiftUI

struct BackgroundView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 36) {
                PhonePreview(wallpaper: model.wallpaper, buttons: model.config.pages.first?.buttons ?? [],
                             showTitles: model.config.showTitles, columns: model.config.columns, rows: model.config.rows)
                VStack(alignment: .leading, spacing: 14) {
                    Text("휴대폰 배경").font(.title2.bold())
                    choice("기본", detail: "검정 단색", on: model.wallpaper == nil) { model.clearWallpaper() }
                    choice("배경화면", detail: model.wallpaper == nil ? "사진을 골라요" : "사진을 바꾸려면 다시 누르세요",
                           on: model.wallpaper != nil, action: pick)
                    Text("바꾸면 휴대폰에 바로 나타나요. 사진은 버튼 화면 뒤에 화면을 꽉 채워 보여요.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider().padding(.vertical, 6)
                    Text("버튼").font(.title2.bold())
                    size("가로 칸 수", $model.config.columns)
                    size("세로 칸 수", $model.config.rows)
                    Text("\(DeckConfig.gridRange.lowerBound)부터 \(DeckConfig.gridRange.upperBound)까지 정할 수 있어요. 한 화면에 \(model.config.columns * model.config.rows)개씩 보이고, 넘치면 옆으로 넘겨요.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Toggle(isOn: $model.config.showTitles) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("버튼 이름 보이기")
                            Text("꺼도 적어 둔 이름은 그대로 남아요.").font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.switch)
                }.frame(maxWidth: 320, alignment: .leading)
            }.padding(32).frame(maxWidth: .infinity, alignment: .leading)
        }.navigationTitle("꾸미기")
    }

    private func choice(_ title: String, detail: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func size(_ title: String, _ value: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number).labelsHidden().textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).frame(width: 48)
            Stepper(title, value: value, in: DeckConfig.gridRange).labelsHidden()
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "배경으로 쓰기"
        if panel.runModal() == .OK, let url = panel.url { model.setWallpaper(url) }
    }
}

private struct PhonePreview: View {
    let wallpaper: NSImage?, buttons: [DeckButton], showTitles: Bool, columns: Int, rows: Int

    private var gap: CGFloat { max(2, 21 / CGFloat(max(columns, rows))) }
    private var side: CGFloat {
        min((182 - gap * CGFloat(columns - 1)) / CGFloat(columns), (330 - gap * CGFloat(rows - 1)) / CGFloat(rows))
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: gap), count: columns), spacing: gap) {
            ForEach(0..<(columns * rows), id: \.self) { i in
                if i < buttons.count {
                    KeyFace(button: buttons[i], selected: false, showTitle: showTitles)
                        .scaleEffect(side / KeyFace.side).frame(width: side, height: side)
                } else {
                    RoundedRectangle(cornerRadius: side * 0.16).fill(.gray.opacity(0.2)).frame(height: side)
                }
            }
        }
        .frame(width: 206, height: 440)
        .background {
            if let wallpaper { Image(nsImage: wallpaper).resizable().scaledToFill() } else { Color.black }
        }
        .clipShape(RoundedRectangle(cornerRadius: 32))
        .overlay { RoundedRectangle(cornerRadius: 32).stroke(.gray.opacity(0.5), lineWidth: 3) }
        .accessibilityLabel("휴대폰 미리보기")
    }
}
