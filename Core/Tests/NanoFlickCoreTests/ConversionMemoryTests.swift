// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@MainActor
struct ConversionMemoryTests {
    @Test func survivesSavingAndIgnoresBrokenData() {
        var saved: Data?
        let memory = ConversionMemory()
        memory.onChange = { saved = $0 }
        memory.learn("けんじ", as: "賢治", insteadOf: "健二")
        #expect(ConversionMemory(saved).text(for: "けんじ") == "賢治")
        #expect(ConversionMemory(Data("x".utf8)).entries.isEmpty)
    }

    @Test func clearingIsSavedToo() {
        var saved: Data?
        let memory = ConversionMemory()
        memory.onChange = { saved = $0 }
        memory.learn("けんじ", as: "賢治", insteadOf: "健二")
        memory.clear()
        #expect(memory.isEmpty && memory.text(for: "けんじ") == nil)
        #expect(saved != nil && ConversionMemory(saved).isEmpty)
    }

    @Test func oldAndLongOnesAreDropped() {
        let memory = ConversionMemory()
        for i in 0...ConversionMemory.limit { memory.learn("よみ\(i)", as: "語\(i)", insteadOf: "") }
        #expect(memory.entries.count == ConversionMemory.limit)
        #expect(memory.text(for: "よみ0") == nil)
        memory.learn(String(repeating: "あ", count: 25), as: "長", insteadOf: "")
        #expect(memory.entries.last?.text != "長")
    }

    @Test func homophonesInSentencesAreOnlyOffered() {
        let memory = ConversionMemory()
        memory.learn("はし", as: "橋", insteadOf: "箸")
        #expect(memory.keepingKana("箸で食べる", reading: "はしでたべる") == "箸で食べる")
        #expect(memory.replacingWords("箸で食べる", reading: "はしでたべる") == "橋で食べる")
    }

    @Test func wordsArePredictedFromTheStartOfTheReading() {
        let memory = ConversionMemory()
        memory.use("がくしゅうもじれつ", as: "学習文字列", clauses: [Clause(length: 9, text: "学習文字列")])
        func predict(_ reading: String, _ converted: String) -> [String] {
            memory.predictions(for: reading, converted: converted).map(\.text)
        }
        #expect(predict("が", "が") == ["学習文字列"])
        #expect(predict("か", "か") == ["学習文字列"]) // 濁点の前
        #expect(predict("がく", "学") == ["学習文字列"])
        #expect(predict("がくしゆ", "学しゆ") == ["学習文字列"]) // 「小」を押す前
        #expect(predict("がくしゅうもじれつ", "学習文字列").isEmpty)
        #expect(predict("がくせ", "学せ").isEmpty)
        #expect(predict("これはがくしゅ", "これは学種") == ["これは学習文字列"])
        #expect(predict("ははがくしゅ", "母学種").isEmpty) // 切れ目が決まらない
        #expect(memory.text(for: "がくしゅうもじれつ") == nil)
    }

    @Test func sentencesAreKeptApartFromTheirClauses() {
        let memory = ConversionMemory()
        memory.use("きょうはいいてんきですね。", as: "今日はいい天気ですね。", clauses: [
            Clause(length: 3, text: "今日"), Clause(length: 1, text: "は"), Clause(length: 2, text: "いい"),
            Clause(length: 3, text: "天気"), Clause(length: 2, text: "です"), Clause(length: 2, text: "ね。"),
        ])
        func predict(_ reading: String) -> [String] { memory.predictions(for: reading, converted: reading).map(\.text) }
        #expect(predict("き") == ["今日は", "今日"] && predict("きょ") == ["今日は", "今日"])
        #expect(predict("きょう") == ["今日は", "今日はいい天気ですね"])
        #expect(predict("て") == ["天気ですね", "天気"])
        #expect(!memory.entries.contains { $0.text == "いい" }) // 打つ手間が減らない
        // 続いた名詞は 1 つの語とみなす
        memory.use("がくしゅうもじれつ", as: "学習文字列", clauses: [Clause(length: 5, text: "学習"), Clause(length: 4, text: "文字列")])
        #expect(predict("が") == ["学習文字列", "学習"])
        // 表記が違えば、文節は覚えない
        memory.use("あれをみた", as: "アレを観た", clauses: [Clause(length: 2, text: "あれ"), Clause(length: 1, text: "を"), Clause(length: 2, text: "見た")])
        #expect(predict("み").isEmpty && predict("あれを") == ["アレを観た"])
    }

    @Test func sentencesEndPhrases() {
        let memory = ConversionMemory()
        memory.use("なっております。つきましては", as: "なっております。つきましては", clauses: [
            Clause(length: 3, text: "なって"), Clause(length: 4, text: "おります"), Clause(length: 1, text: "。"),
            Clause(length: 4, text: "つきまし"), Clause(length: 2, text: "ては"),
        ])
        #expect(memory.predictions(for: "つき", converted: "つき").map(\.text) == ["つきましては", "つきまし"])
    }

    @Test func marksAndSmallKanaCanBeLeftOut() {
        let memory = ConversionMemory()
        func use(_ reading: String, _ text: String) {
            memory.use(reading, as: text, clauses: [Clause(length: reading.count, text: text)])
        }
        func predict(_ reading: String) -> [String] { memory.predictions(for: reading, converted: reading).map(\.text) }
        use("だっこ", "だっこ")
        #expect(predict("たつこ") == ["だっこ"] && predict("たつ") == ["だっこ"] && predict("だつ") == ["だっこ"])
        #expect(predict("だっこ").isEmpty && predict("たづ").isEmpty) // 付けて打った字は、そのとおりに探す
        use("ぱーてぃー", "パーティー")
        #expect(predict("はーてい") == ["パーティー"])
        use("たつまき", "竜巻")
        use("だっしゅつ", "脱出")
        #expect(predict("たつ") == ["竜巻", "脱出", "だっこ"]) // 打ったとおりのものが先
    }

    @Test func shortKanaWordsAreLearned() {
        let memory = ConversionMemory()
        func predict(_ reading: String) -> [String] { memory.predictions(for: reading, converted: reading).map(\.text) }
        memory.use("ちゃぷ", as: "ちゃぷ", clauses: [Clause(length: 3, text: "ちゃぷ")])
        #expect(predict("ち") == ["ちゃぷ"])
        memory.use("みずがどぼん", as: "水がどぼん", clauses: [
            Clause(length: 2, text: "水"), Clause(length: 1, text: "が"), Clause(length: 3, text: "どぼん"),
        ])
        #expect(predict("ど") == ["どぼん"])
        memory.use("これ", as: "これ", clauses: [Clause(length: 2, text: "これ")])
        #expect(predict("こ").isEmpty) // 2 文字のかなは覚えない
    }

    @Test func recentWordsComeFirstAndChoicesAreKept() {
        let memory = ConversionMemory()
        func use(_ reading: String, _ text: String) {
            memory.use(reading, as: text, clauses: [Clause(length: reading.count, text: text)])
        }
        memory.learn("がくしゅう", as: "学修", insteadOf: "学習")
        use("がくせい", "学生")
        #expect(memory.predictions(for: "がく", converted: "学").map(\.text) == ["学生", "学修"])
        use("がくしゅう", "学修")
        #expect(memory.predictions(for: "がく", converted: "学").map(\.text) == ["学修", "学生"])
        for i in 0...ConversionMemory.wordLimit { use("かきく", "語\(i)") }
        #expect(memory.text(for: "がくしゅう") == "学修")
        #expect(memory.entries.count == ConversionMemory.wordLimit + 1)
        #expect(memory.predictions(for: "が", converted: "が").map(\.text) == ["学修"])
    }

    @Test func choicesSavedByOlderVersionsStillWork() {
        let old = Data(#"[{"reading":"けんじ","text":"賢治","plain":"健二"}]"#.utf8)
        #expect(ConversionMemory(old).text(for: "けんじ") == "賢治")
    }

    @Test func onlyWholeMailDomainsAreLearned() {
        func learned(_ reading: String, as text: String? = nil, after context: String = "") -> [String] {
            let memory = ConversionMemory()
            memory.useDomains(in: reading, as: text ?? reading, context: context)
            return memory.entries.map(\.text)
        }
        #expect(learned("taro.yamada@mail.example.co.jp") == ["@mail.example.co.jp"])
        #expect(learned("れんらくはtaro@example.comへ", as: "連絡はtaro@example.comへ") == ["@example.com"])
        #expect(learned("@example.com", after: "taro") == ["@example.com"])
        #expect(learned("taro@example.com.") == ["@example.com"])
        // SNS の ID、打ちかけ、変換で変わったもの
        #expect(learned("@taro").isEmpty && learned("@taro.yamada").isEmpty && learned("よろしく@taro").isEmpty)
        #expect(learned("taro@example").isEmpty && learned("taro@example.c").isEmpty && learned("taro@example..com").isEmpty)
        #expect(learned("taro@example.com", as: "taro＠example.com").isEmpty)
        // 「@」の後ろは 24 字まで
        #expect(learned("taro@" + String(repeating: "a", count: 20) + ".com").count == 1)
        #expect(learned("taro@" + String(repeating: "a", count: 21) + ".com").isEmpty)
    }

    @Test func domainsFollowTheConvertedTextNewestFirst() {
        let memory = ConversionMemory()
        for domain in ["a.example", "b.example", "c.example", "d.example", "b.example"] {
            memory.useDomains(in: "x@" + domain, as: "x@" + domain, context: "")
        }
        func predict(_ reading: String, _ converted: String) -> [String] { memory.predictions(for: reading, converted: converted).map(\.text) }
        #expect(predict("れんらくはy@", "連絡はy@") == ["連絡はy@b.example", "連絡はy@d.example", "連絡はy@c.example"])
        #expect(predict("y@a", "y@a") == ["y@a.example"])
        #expect(predict("y@a.example", "y@a.example").isEmpty && predict("@", "@").isEmpty && predict("y@", "y＠").isEmpty)
    }

    @Test func englishWordsAreLearnedAndPredicted() {
        let memory = ConversionMemory()
        func predict(_ reading: String) -> [String] { memory.predictions(for: reading, converted: reading).map(\.text) }
        memory.use("nanoflick", as: "nanoflick", clauses: [])
        #expect(predict("n") == ["nanoflick"])
        #expect(predict("na") == ["nanoflick"])
        #expect(predict("nanoflick").isEmpty)

        memory.use("iPhone", as: "iPhone", clauses: [])
        #expect(predict("ip") == ["iPhone"])
        #expect(memory.wholeCorrections(for: "iphone").map(\.text) == ["iPhone"])
        #expect(predict("IP").isEmpty)

        memory.use("a", as: "a", clauses: [])
        #expect(memory.entries.allSatisfy { $0.text != "a" })
    }

    @Test func partsOfOtherWordsAreLeftAlone() {
        let memory = ConversionMemory()
        memory.learn("とき", as: "とき", insteadOf: "時")
        memory.learn("なか", as: "なか", insteadOf: "中")
        #expect(memory.keepingKana("その時は", reading: "そのときは") == "そのときは")
        #expect(memory.keepingKana("時々", reading: "ときどき") == "時々")
        #expect(memory.keepingKana("真ん中", reading: "まんなか") == "真ん中")
        #expect(memory.keepingKana("時間", reading: "じかん") == "時間")
    }
}
