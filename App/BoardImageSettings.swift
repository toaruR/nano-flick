// SPDX-License-Identifier: MIT

import NanoFlickCore
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class BoardImageSettings: ObservableObject {
    @Published private(set) var style: BoardImageStyle?
    @Published private(set) var preview: UIImage?
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    /// クリップボードに置いたので、ペーストの許可を聞かれることがある。
    @Published private(set) var sent = false
    /// 増えたら、キーボードを開き直して画像を反映させる。
    @Published private(set) var reopenRequests = 0

    private let store = SharedFolder.group?.images ?? .own

    init() { show(store.style()) }

    func choose(_ item: PhotosPickerItem) async {
        guard !isSaving else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
            let store = store, screen = UIScreen.main
            let short = Double(min(screen.bounds.width, screen.bounds.height))
            let long = Double(max(screen.bounds.width, screen.bounds.height))
            let scale = Double(screen.scale)
            show(try await Task.detached {
                try store.save(imageData: data, screenShort: short, screenLong: long, scale: scale)
            }.value)
            send()
        } catch {
            errorMessage = "画像を読み込めませんでした。別の画像を選んでください。"
        }
    }

    func setOpacity(_ value: Double) {
        style?.keyOpacity = value
        sent = false
    }

    func saveOpacity() {
        guard let style else { return }
        do {
            try store.save(style)
            send(reopen: false) // 続けて調整できるように、キーボードは開かない
        } catch { errorMessage = "キーの濃さを保存できませんでした。" }
    }

    /// キーボードに渡す。共有の場所があれば、もう保存してあるので、開き直すだけでよい。
    func send(reopen: Bool = true) {
        do {
            if SharedFolder.group == nil { KeyboardMail.send(try store.package(), as: BoardImageStore.packageType) }
            sent = true
            errorMessage = nil
            if reopen { reopenRequests += 1 }
        } catch {
            errorMessage = "画像を送れませんでした。画像を選び直してください。"
        }
    }

    func remove() {
        store.remove()
        errorMessage = nil
        show(nil)
        send()
    }

    private func show(_ style: BoardImageStyle?) {
        self.style = style
        sent = false
        preview = style.flatMap { UIImage(contentsOfFile: store.imageURL($0, landscape: false, quality: .full).path) }
    }
}

struct BoardImageSection: View {
    @ObservedObject var settings: BoardImageSettings
    /// 体験の前か、期限が切れている。画像を外すことだけはできる。
    var isLocked = false
    @State private var picked: PhotosPickerItem?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Section {
            if let style = settings.style, let preview = settings.preview {
                sample(preview, opacity: style.keyOpacity)
                VStack(alignment: .leading) {
                    Text("キーの濃さ")
                    Slider(
                        value: Binding(get: { style.keyOpacity }, set: { settings.setOpacity($0) }),
                        in: BoardImageStyle.opacityRange
                    ) { Text("キーの濃さ") } onEditingChanged: { editing in
                        if !editing { settings.saveOpacity() }
                    }
                }
                .disabled(isLocked)
            }
            // 中身のクロージャからは settings に触れない (Sendable)
            let title = settings.style == nil ? "画像を選ぶ" : "画像を替える"
            PhotosPicker(selection: $picked, matching: .images) { Text(title) }
            .disabled(settings.isSaving || isLocked)
            if isLocked {
                Text("画像の追加・変更と、キーの濃さの変更はロック中です。上の「盤面の調整」で確認できます。").font(.footnote).foregroundStyle(.secondary)
            }
            if settings.isSaving { ProgressView() }
            if settings.style != nil {
                Button("画像を外す", role: .destructive) { settings.remove() }
                    .disabled(settings.isSaving)
            }
            if SharedFolder.group == nil {
                Button("キーボードへ送り直す") { settings.send() }
                    .disabled(settings.isSaving)
            }
            if settings.sent {
                Text(KeyboardMail.notice("変わります")).font(.footnote).foregroundStyle(.secondary)
            }
            if let error = settings.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("盤面の背景画像")
        } footer: {
            Text((SharedFolder.group == nil ? "背景画像を使うには、設定でテナリフリックの「フルアクセスを許可」をオンにしてください。画像はクリップボードを通してキーボードに渡すので、クリップボードの中身が置き換わります。" : "") + "メモリが足りないときは、粗い画像にするか、画像なしで表示します。")
        }
        .onChange(of: picked) { item in
            guard let item else { return }
            picked = nil
            Task { await settings.choose(item) }
        }
    }

    /// 実際の盤面と同じ色で、読みやすさを確かめる見本。
    private func sample(_ image: UIImage, opacity: Double) -> some View {
        let dark = colorScheme == .dark
        func color(_ tone: BoardImageTone) -> Color { Color(white: tone.white, opacity: tone.alpha) }
        return Color.clear
            .frame(height: 150)
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .overlay { color(.veil(dark: dark)) }
            .overlay {
                VStack(spacing: 6) {
                    ForEach([["数英", "あ", "か", "さ", "⌫"], ["読み", "た", "な", "は", "空白"]], id: \.self) { row in
                        HStack(spacing: 6) {
                            ForEach(row, id: \.self) { label in
                                let isKana = label == row[1] || label == row[2] || label == row[3]
                                Text(label)
                                    .font(.system(size: isKana ? 24 : 16))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(color(.key(isKana ? .character : .function, dark: dark, opacity: opacity)),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("背景画像の見本")
    }
}
