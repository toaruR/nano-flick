// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@Suite("アプリからキーボードへの受け渡し")
struct SharedFolderTests {
    private func withFolder(_ body: (SharedFolder, URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        try body(SharedFolder(url), url)
    }

    @Test("何も書いていなければ、設定も依頼もなく、体験の開始前")
    func empty() throws {
        try withFolder { folder, _ in
            #expect(folder.settings == nil)
            #expect(folder.forgetRequest == nil)
            #expect(folder.entitlement == Entitlement())
            #expect(folder.images.style() == nil)
        }
    }

    @Test("書いたものを読み直せる")
    func roundTrip() throws {
        try withFolder { folder, _ in
            var settings = KeyboardSettings()
            settings.haptics = true
            try folder.save(settings)
            #expect(folder.settings == settings)
            let item = Entitlement(trialStart: Date(timeIntervalSince1970: 1_800_000_000), isPurchased: true)
            try folder.save(item)
            #expect(folder.entitlement == item)
        }
    }

    @Test("初回に移した設定と辞書は、設定変更や全削除のあとも古いデータへ戻らない")
    func migrate() throws {
        try withFolder { folder, _ in
            var settings = KeyboardSettings()
            settings.qwerty = true
            var dictionary = UserDictionary()
            let word = try #require(UserDictionary.Word(reading: "ためし", text: "試し"))
            dictionary.add(word, replacing: nil)
            try folder.migrate(settings: settings, dictionary: dictionary)
            #expect(folder.settings == settings)
            #expect(folder.dictionary == dictionary)

            try folder.save(KeyboardSettings())
            try folder.save(UserDictionary())
            try folder.migrate(settings: settings, dictionary: dictionary)
            #expect(folder.settings == KeyboardSettings())
            #expect(folder.dictionary == UserDictionary())
        }
    }

    @Test("学習を消す依頼は、出すたびに変わる")
    func forget() throws {
        try withFolder { folder, _ in
            try folder.requestForget()
            let first = folder.forgetRequest
            #expect(first != nil)
            #expect(folder.forgetRequest == first)
            try folder.requestForget()
            #expect(folder.forgetRequest != first)
        }
    }

    @Test("壊れた記録は、ないものとして扱う")
    func broken() throws {
        try withFolder { folder, url in
            for name in ["settings", "entitlement", "forget"] {
                try Data("x".utf8).write(to: url.appendingPathComponent(name + ".json"))
            }
            #expect(folder.settings == nil)
            #expect(folder.forgetRequest == nil)
            #expect(folder.entitlement == Entitlement())
        }
    }
}
