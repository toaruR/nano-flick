// SPDX-License-Identifier: MIT

import SwiftUI

@main
struct NanoFlickApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    /// 「0.0.12 (12)」の形。project.yml で決めた版とビルド番号。
    private static let version: String = {
        func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
        return "\(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))"
    }()

    @State private var text = ""
    @StateObject private var image = BoardImageSettings()
    @State private var isTyping = false

    var body: some View {
        NavigationStack {
            Form {
                Section("使い方") {
                    Text("設定 → 一般 → キーボード → キーボード → 新しいキーボードを追加 で「テナリフリック」を選びます。フルアクセスは、ユーザー辞書、背景画像、下の「キーボードの設定」を使うときだけ要ります。")
                    Button("設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Section("ためし打ち") {
                    TryField(text: $text, isTyping: $isTyping)
                        .frame(height: 110)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(TryField.placeholder).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    Button("文字を消す") { text = "" }
                }
                Section {
                    NavigationLink("ユーザー辞書") { UserDictionaryView() }
                }
                BoardImageSection(settings: image)
                KeyboardSettingsSection()
                Section {
                    NavigationLink("ライセンス") { LicensesView() }
                    LabeledContent("バージョン", value: Self.version).textSelection(.enabled)
                }
            }
            .navigationTitle("テナリフリック")
            .onChange(of: image.reopenRequests) { reopenKeyboard() }
        }
    }

    /// キーボードは開いたときに画像を受け取るので、いったん閉じて開き直す。
    private func reopenKeyboard() {
        isTyping = false
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            isTyping = true
        }
    }
}

struct LicensesView: View {
    private static let files = (Bundle.main.urls(forResourcesWithExtension: "txt", subdirectory: "Licenses") ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    var body: some View {
        List(Self.files, id: \.self) { url in
            NavigationLink(url.deletingPathExtension().lastPathComponent) {
                ScrollView {
                    Text((try? String(contentsOf: url, encoding: .utf8)) ?? "")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
        }
        .navigationTitle("ライセンス")
    }
}
