// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@MainActor
struct UserDictionaryTests {
    private func dictionary(_ words: [(String, String)]) -> UserDictionary {
        var result = UserDictionary()
        for (reading, text) in words { result.add(.init(reading: reading, text: text)!) }
        return result
    }

    @Test func readingIsNormalizedAndChecked() {
        #expect(UserDictionary.Word(reading: " メアド ", text: " a@example.com ") == .init(reading: "めあど", text: "a@example.com"))
        #expect(UserDictionary.Word(reading: "サーバー", text: "鯖")?.reading == "さーばー")
        for reading in ["", "abc", "漢字", "め あ", "ー", String(repeating: "あ", count: 25)] {
            #expect(UserDictionary.Word(reading: reading, text: "語") == nil)
        }
        #expect(UserDictionary.Word(reading: "あ", text: " ") == nil)
        #expect(UserDictionary.Word(reading: "あ", text: String(repeating: "語", count: 201)) == nil)
    }

    @Test func wordsAreEditedAndSaved() throws {
        var words = dictionary([("にほん", "二本松"), ("あ", "亜"), ("あ", "亜")])
        #expect(words.words.map(\.text) == ["亜", "二本松"])
        words.add(.init(reading: "あ", text: "阿")!, replacing: words.words[0])
        #expect(words.words.map(\.text) == ["阿", "二本松"])
        #expect(try JSONDecoder().decode(UserDictionary.self, from: words.data) == words)
        words.remove(words.words[0])
        #expect(words.words.map(\.text) == ["二本松"])
    }

    @Test func limitIsKeptButEditingStillWorks() {
        var words = dictionary((0..<UserDictionary.limit).map { ("あ", "\($0)") })
        let isAdded = words.add(.init(reading: "い", text: "語")!)
        #expect(!isAdded)
        let isReplaced = words.add(.init(reading: "い", text: "語")!, replacing: words.words[0])
        #expect(isReplaced)
        #expect(words.words.count == UserDictionary.limit)
    }

    @Test func wordsArePredictedWhileTyping() {
        let words = dictionary([("めあど", "a@example.com")])
        func found(_ reading: String, _ converted: String) -> [String] { words.predictions(for: reading, converted: converted).map(\.text) }
        #expect(found("め", "目").isEmpty)
        #expect(found("めあ", "目あ") == ["a@example.com"])
        #expect(found("めあど", "メアド").isEmpty) // 打ち終えた語は、予測でなく候補に出る
        #expect(found("これはめあど", "これはメアド") == ["これはa@example.com"])
    }

    @Test func removedWordsAreForgotten() {
        let memory = ConversionMemory()
        memory.learn("めあど", as: "a@example.com", insteadOf: "メアド")
        memory.learn("けんじ", as: "賢治", insteadOf: "健二")
        memory.forget([.init(reading: "めあど", text: "a@example.com")!])
        #expect(memory.entries.map(\.text) == ["賢治"])
    }

    @Test func predictedWordKeepsItsChosenMemory() {
        let memory = ConversionMemory()
        memory.learn("めあど", as: "a@example.com", insteadOf: "メアド")
        memory.use(dictionary([("めあど", "a@example.com")]).predictions(for: "めあ", converted: "目あ")[0].entry)
        #expect(memory.text(for: "めあど") == "a@example.com")
    }
}
