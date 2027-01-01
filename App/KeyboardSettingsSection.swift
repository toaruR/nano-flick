// SPDX-License-Identifier: MIT

import NanoFlickCore
import SwiftUI
import UIKit

/// アプリとキーボードは保存場所を共有できないので、クリップボードで渡す。10 分で消え、ほかの端末には送られない。
@MainActor
enum KeyboardMail {
    private static let types = [BoardImageStore.packageType, KeyboardSettings.packageType, KeyboardSettings.forgetType, UserDictionary.packageType]

    static func send(_ data: Data, as type: String) {
        let board = UIPasteboard.general
        var item: [String: Any] = [:]
        // まだ受け取られていない、ほかの種類も残す
        for old in types where board.contains(pasteboardTypes: [old]) { item[old] = board.data(forPasteboardType: old) }
        item[type] = data
        board.setItems([item], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
    }
}

struct KeyboardSettingsSection: View {
    @State private var settings = KeyboardSettings.load()
    @State private var isAsking = false
    @State private var message: String?

    var body: some View {
        Section {
            Toggle("キーを押したときの音", isOn: $settings.clicks)
            Toggle("キーを押したときの振動", isOn: $settings.haptics)
            Toggle("続きの予測", isOn: $settings.predictsNext)
            Toggle("英字をQWERTY配列にする", isOn: $settings.qwerty)
            Toggle("メモリと変換の速さを表示", isOn: $settings.showsStatus)
            Button("設定をキーボードへ送り直す") { send() }
            Button("学習を消す", role: .destructive) { isAsking = true }
                .confirmationDialog("キーボードが覚えた表記と、続けて使った語の並びをすべて消しますか？", isPresented: $isAsking, titleVisibility: .visible) {
                    Button("すべて消す", role: .destructive) {
                        KeyboardMail.send(Data([1]), as: KeyboardSettings.forgetType)
                        message = "10 分以内にキーボードを開くと消えます。"
                    }
                }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("キーボードの設定")
        } footer: {
            Text("設定はクリップボードを通して渡すので、「フルアクセスを許可」が要ります。振動にも要ります。音は、iPhone の設定の「サウンドと触覚」でキーボードの音を切っていると鳴りません。続きの予測は、続けて確定した文や語の並びをキーボードの中に覚え、確定したあとに次の候補として出します。オフの間は覚えません。")
        }
        .onChange(of: settings) { _ in send() }
    }

    private func send() {
        settings.save()
        KeyboardMail.send(settings.data, as: KeyboardSettings.packageType)
        message = "10 分以内にキーボードを開くと変わります。"
    }
}
