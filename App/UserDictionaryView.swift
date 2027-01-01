// SPDX-License-Identifier: MIT

import NanoFlickCore
import SwiftUI

/// 登録した語の一覧。変えるたびに、キーボードへ渡す。
struct UserDictionaryView: View {
    /// 登録か編集をしている語。
    private struct Draft: Identifiable {
        let id = UUID()
        let old: UserDictionary.Word?
    }

    @State private var dictionary = UserDictionary.load()
    @State private var draft: Draft?
    @State private var message: String?
    @State private var sendFailed = false

    var body: some View {
        List {
            Section {
                Button("語を登録") { draft = Draft(old: nil) }
                    .disabled(dictionary.words.count >= UserDictionary.limit)
                // 共有の場所に書ける署名では、書けなかったときだけ送り直せるようにする
                if SharedFolder.group == nil ? (!dictionary.words.isEmpty || message != nil) : sendFailed {
                    Button("キーボードへ送り直す") { send() }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("読みを打つと、登録した語が 2 番目の候補から並びます。一度選ぶと、次から最初の候補になります。「学習を消す」では消えません。")
                if SharedFolder.group == nil {
                    Text("クリップボードを通して渡すので、「フルアクセスを許可」が要り、変えるたびにクリップボードの中身が置き換わります。")
                }
            }
            if !dictionary.words.isEmpty {
                Section("登録した語（\(dictionary.words.count) 件）") {
                    ForEach(dictionary.words, id: \.self) { word in
                        Button { draft = Draft(old: word) } label: {
                            VStack(alignment: .leading) {
                                Text(word.text).foregroundStyle(Color.primary)
                                Text(word.reading).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { places in
                        for word in places.map({ dictionary.words[$0] }) { dictionary.remove(word) }
                        send()
                    }
                }
            }
        }
        .navigationTitle("ユーザー辞書")
        .toolbar { if !dictionary.words.isEmpty { EditButton() } }
        .sheet(item: $draft) { draft in
            WordEditor(old: draft.old) { word in
                guard word != draft.old else { return }
                dictionary.add(word, replacing: draft.old)
                send()
            }
        }
    }

    private func send() {
        dictionary.save()
        do {
            if let group = SharedFolder.group {
                try group.save(dictionary)
            } else {
                KeyboardMail.send(dictionary.data, as: UserDictionary.packageType)
            }
            sendFailed = false
            message = KeyboardMail.notice("反映されます")
        } catch {
            sendFailed = true
            message = "キーボードに伝えられませんでした。もう一度試してください。"
        }
    }
}

private struct WordEditor: View {
    let old: UserDictionary.Word?
    let onSave: (UserDictionary.Word) -> Void
    @State private var reading: String
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(old: UserDictionary.Word?, onSave: @escaping (UserDictionary.Word) -> Void) {
        self.old = old
        self.onSave = onSave
        _reading = State(initialValue: old?.reading ?? "")
        _text = State(initialValue: old?.text ?? "")
    }

    private var word: UserDictionary.Word? { UserDictionary.Word(reading: reading, text: text) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("語（例: 田中 太郎）", text: $text)
                    // この組み合わせを見て、キーボードは変換を止める (KeyboardViewController.isReadingField)
                    TextField("読み（例: たなか）", text: $reading)
                        .keyboardType(.twitter)
                        .submitLabel(.done)
                } footer: {
                    Text("読みは、ひらがなかカタカナで \(UserDictionary.maxReading) 文字まで。語は \(UserDictionary.maxText) 文字まで。")
                }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            }
            .navigationTitle(old == nil ? "語を登録" : "語を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let word { onSave(word) }
                        dismiss()
                    }
                    .disabled(word == nil)
                }
            }
        }
    }
}
