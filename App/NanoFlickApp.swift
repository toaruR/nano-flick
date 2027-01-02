// SPDX-License-Identifier: MIT

import NanoFlickCore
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
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    @State private var isTyping = false
    @State private var sharedMigrationFailed = false

    var body: some View {
        NavigationStack {
            Form {
                if !Device.canConvert {
                    Section { Text("この機種では、かな漢字変換を使えません。かなの入力だけができます。変換には、A13 以降のチップを載せた機種が必要です。") }
                }
                Section("使い方") {
                    Text("設定 → 一般 → キーボード → キーボード → 新しいキーボードを追加 で「テナリフリック」を選びます。フルアクセスは、\(SharedFolder.group == nil ? "ユーザー辞書、背景画像、下の「キーボードの設定」、キーを押したときの振動" : "キーを押したときの振動")を使うときだけ要ります。")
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
                if Store.isSelling { StoreSection(store: store) }
                BoardImageSection(settings: image, isLocked: !store.canAdjust)
                KeyboardSettingsSection()
                Section {
                    NavigationLink("ライセンス") { LicensesView() }
                    LabeledContent("バージョン", value: Self.version).textSelection(.enabled)
                }
                Section {
                    Link("プライバシーポリシー", destination: URL(string: "https://denkasi.com/tenari-flick/ios/privacy.html")!)
                    Link("サポート", destination: URL(string: "https://denkasi.com/tenari-flick/ios/")!)
                }
            }
            .navigationTitle("テナリフリック")
            .onChange(of: image.reopenRequests) { reopenKeyboard() }
            .task(id: phase) {
                guard phase == .active else { return }
                migrateSharedData()
                await store.reload()
            }
            .alert("設定とユーザー辞書を共有できませんでした", isPresented: $sharedMigrationFailed) {
                Button("もう一度試す") { migrateSharedData() }
                Button("閉じる", role: .cancel) {}
            }
        }
    }

    private func migrateSharedData() {
        guard let group = SharedFolder.group else { return }
        do {
            try group.migrate(settings: KeyboardSettings.load(), dictionary: UserDictionary.load())
        } catch {
            sharedMigrationFailed = true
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
    private static let meaningSources = Bundle.main.builtInPlugInsURL?
        .appendingPathComponent("Keyboard.appex/Dictionaries/meanings-sources.tsv")
    private static let dictionaryRelease: URL? = {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return nil }
        return URL(string: "https://github.com/toaruR/nano-flick/releases/tag/dictionary-data-v\(version)-\(build)")
    }()

    var body: some View {
        List {
            Section("辞書データ") {
                if let url = Self.dictionaryRelease { Link("この版の加工辞書を入手", destination: url) }
                if let url = Self.meaningSources, FileManager.default.fileExists(atPath: url.path) {
                    ShareLink(item: url) { Text("語義ごとの出典一覧を共有") }
                }
            }
            Section("辞書の配布元と文書") {
                Link("EDRDG のライセンス", destination: URL(string: "https://www.edrdg.org/edrdg/licence.html")!)
                Link("JMdict の文書", destination: URL(string: "https://www.edrdg.org/wiki/JMdict-EDICT_Dictionary_Project.html")!)
                Link("KRADFILE の文書", destination: URL(string: "https://www.edrdg.org/krad/kradinf.html")!)
                Link("KANJIDIC2 の文書", destination: URL(string: "https://www.edrdg.org/kanjidic/kanjidic2_dtdh.html")!)
            }
            ForEach(Self.files, id: \.self) { url in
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
        }
        .navigationTitle("ライセンス")
    }
}
