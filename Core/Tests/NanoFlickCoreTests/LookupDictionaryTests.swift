// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

/// 小さな辞書を置いたフォルダー。
func makeLookup(extraCorrections: [String] = []) -> LookupDictionary {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Lookup-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = [
        "translations": ["日本\tにほん\tJapan", "日本\tにっぽん\tNippon", "林檎\tりんご\tapple;apple tree"],
        "countries": ["日本\tJapan;🇯🇵"],
        "emoji": ["りんご\t🍎;🍏", "日本\t🗾"],
        "kaomoji": ["かおもじ\t(^o^)", "かおもじ\t;-)", "にほん\t(^o^)"],
        "emoji-groups": ["0\t1\t😀", "0\t0.6\t😁", "0\t16\t🫩", "9\t2\t🇯🇵"],
        "meanings": ["日本\t東アジアの国", "日曜\t週の最初の日"],
        "radicals": ["かける\t欠\t", "き\t木\t", "ごんべん\t言\t*", "ひへん\t日\t*", "ひへん\t火\t*", "ふるとり\t隹\t*"],
        "kanji-parts": ["語\t言五口", "誰\t言隹", "焼\t火十儿", "明\t日月"],
        "corrections": ["がつこう\tがっこう\t学校\t", "きよう\tきょう\t今日\t*", "つこう\tつごう\t都合\t"] + extraCorrections,
        "english": ["hell\t35", "hello\t20", "help\t10", "helpful\t20", "world\t10"],
    ]
    for (name, lines) in files {
        // 漢字の表は、よく使う順のまま
        let sorted = name == "kanji-parts" ? lines : lines.sorted { $0.split(separator: "\t")[0].utf8.lexicographicallyPrecedes($1.split(separator: "\t")[0].utf8) }
        try! (sorted.joined(separator: "\n") + "\n").write(to: directory.appendingPathComponent(name + ".tsv"), atomically: true, encoding: .utf8)
    }
    return LookupDictionary(directory: directory)
}

@Suite struct LookupDictionaryTests {
    @Test func findsEveryKeyAndNothingElse() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Table-\(UUID().uuidString).tsv")
        let keys = (0..<500).map { "語\($0)" }.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        try keys.map { "\($0)\t値\($0)\n\($0)\t二\n" }.joined().write(to: url, atomically: true, encoding: .utf8)
        let table = try #require(SortedTable(url: url))
        for key in keys { #expect(table.values(for: key) == ["値" + key, "二"]) }
        for key in ["", "語", "語5000", "あ", "龠", "語1 "] { #expect(table.values(for: key).isEmpty) }
        #expect(table.rows(withPrefix: "語49").count == 22)
        #expect(SortedTable(url: url.appendingPathExtension("none")) == nil)
    }

    @Test func extrasFollowTheReading() {
        let lookup = makeLookup()
        #expect(lookup.extras(reading: "にほん", surfaces: ["日本"]) == ["Japan", "🇯🇵", "🗾"])
        #expect(lookup.extras(reading: "りんご", surfaces: ["林檎", "りんご"]) == ["apple", "apple tree", "🍎", "🍏"])
        #expect(lookup.extras(reading: "x", surfaces: ["y"]).isEmpty)
        #expect(lookup.meaning(of: "日本") == "東アジアの国")
        #expect(lookup.meaning(of: "日") == nil)
    }

    @MainActor @Test func correctionsKeepTheRestOfTheReading() {
        let lookup = makeLookup()
        func likely(_ reading: String, _ converted: String) -> [String] { lookup.corrections(for: reading, converted: converted).likely.map(\.text) }
        #expect(likely("がつこう", "月光") == ["学校"]) // 「が」の後ろの「つこう」は直さない
        #expect(likely("がつこうに", "月光に") == ["学校に"])
        #expect(likely("これはがつこうから", "これは月光から") == ["これは学校から"])
        #expect(lookup.corrections(for: "これはがつこうから", converted: "これは月光から").likely.first?.reading == "これはがっこうから")
        // 打った読みにも語があるものは、文の中では疑わず、全体のときだけ後ろに出す
        #expect(likely("きよう", "器用").isEmpty && likely("これはきよう", "これは器用").isEmpty)
        #expect(lookup.corrections(for: "きよう", converted: "器用").others.map(\.text) == ["今日"])
        #expect(likely("がっこう", "学校").isEmpty && likely("", "").isEmpty)
    }

    @Test func symbolGroups() {
        let lookup = makeLookup()
        var recent = RecentSymbols()
        #expect(lookup.symbolGroups(.emoji, recent: recent, maxEmojiVersion: 15).map(\.items) == [["😀", "😁"], ["🇯🇵"]])
        #expect(lookup.symbolGroups(.emoji, recent: recent, maxEmojiVersion: 16)[0].items == ["😀", "😁", "🫩"])
        recent.use("(^o^)")
        recent.use(";-)")
        recent.use("(^o^)")
        let groups = lookup.symbolGroups(.kaomoji, recent: recent, maxEmojiVersion: 15)
        #expect(groups.map(\.title) == ["最近", "すべて"])
        #expect(groups[0].items == ["(^o^)", ";-)"])
        for i in 0..<100 { recent.use("\(i)") }
        #expect(recent.items.count == RecentSymbols.limit && recent.items[0] == "99")
        #expect(RecentSymbols(recent.items) == recent)
    }

    @Test(arguments: [true, false]) func symbolKeysReplaceTheCloseKey(needsGlobe: Bool) {
        for id in LayoutId.allCases where !id.isQwerty {
            let keys = Layouts.keys(id, needsGlobe: needsGlobe, isComposing: false, enterLabel: "改行")
            #expect(keys.contains { $0.action == .symbols(.emoji) } && keys.contains { $0.action == .symbols(.kaomoji) })
            #expect(!keys.contains { $0.action == .dismiss })
            #expect(Set(keys.map(\.slot)).count == keys.count)
            #expect(abs(keys.reduce(0) { $0 + $1.rect.width * $1.rect.height } - 1) < 1e-9) // 重なりも空きもない
        }
    }

    @Test func radicals() {
        let lookup = makeLookup()
        #expect(lookup.kanji(byRadicals: "ごんべんにふるとり") == ["誰"])
        #expect(lookup.kanji(byRadicals: "ごんべん") == ["語", "誰"])
        #expect(lookup.kanji(byRadicals: "ひへん") == ["焼", "明"]) // 日と火の両方
        // ふだんの文は部首とみなさない
        for text in ["きにかける", "き", "ごんべんに", "にごんべん", "", "に"] { #expect(lookup.kanji(byRadicals: text).isEmpty, "\(text)") }
    }

    @Test func completions() {
        let lookup = makeLookup()
        #expect(lookup.completions(of: "he") == ["help", "hello", "helpful", "hell"])
        #expect(lookup.completions(of: "Hel") == ["Help", "Hello", "Helpful", "Hell"])
        #expect(lookup.completions(of: "HEL").first == "HELP")
        #expect(lookup.completions(of: "h").isEmpty)
        #expect(lookup.completions(of: "help") == ["helpful"])
    }

    @MainActor @Test func readingIndexMatchesBaseAndCorrectionRules() throws {
        let lexicon = try #require(makeLexicon([
            "がっこう": [("学校", 3000)],
            "つくっ": [("作っ", 3200)],
            "きょう": [("今日", 2500)],
            "きよう": [("器用", 3200)],
            "あいぴーしーしー": [("IPCC", 4000)],
        ]))
        let indexData = ReadingIndex.buildData(lexicon: lexicon, extraWords: [
            ("でばっぐ", ["デバッグ"]),
        ])
        let index = try #require(ReadingIndex(data: indexData))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lookup = LookupDictionary(directory: dir, lexicon: lexicon, readingIndex: index)

        let base = ReadingCorrections.forConversion(lookup: lookup, lexicon: lexicon, memory: nil,
                                                    typed: "つくつて", converted: "つくつて")
        #expect(base.likely.contains { $0.reading == "つくって" && $0.text == "作って" })
        let school = ReadingCorrections.forConversion(lookup: lookup, lexicon: lexicon, memory: nil,
                                                      typed: "かつこう", converted: "かつこう")
        #expect(school.likely.contains { $0.reading == "がっこう" && $0.text == "学校" })
        let wrong = ReadingCorrections.forConversion(lookup: lookup, lexicon: lexicon, memory: nil,
                                                     typed: "ぱつこう", converted: "ぱつこう")
        #expect(!wrong.likely.contains { $0.text == "学校" })
        let extra = ReadingCorrections.forConversion(lookup: lookup, lexicon: lexicon, memory: nil,
                                                     typed: "てはつく", converted: "てはつく")
        #expect(extra.likely.contains { $0.reading == "でばっぐ" && $0.text == "デバッグ" })

        let weak = lookup.corrections(for: "きよう", converted: "器用")
        #expect(weak.likely.isEmpty && weak.others.contains { $0.reading == "きょう" && $0.text == "今日" })
        let handakuten = lookup.corrections(for: "あいびーしーしー", converted: "あいびーしーしー")
        #expect(handakuten.likely.contains { $0.reading == "あいぴーしーしー" && $0.text == "IPCC" })

        if let root = ProcessInfo.processInfo.environment["NANO_FLICK_TEST_DICTIONARIES"] {
            let realDir = URL(fileURLWithPath: root, isDirectory: true)
            let realLexiconURL = realDir.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("model/lexicon.dict")
            if let realLexicon = Lexicon(url: realLexiconURL) {
                let realLookup = LookupDictionary(directory: realDir, lexicon: realLexicon)
                #expect(ReadingCorrections.forConversion(lookup: realLookup, lexicon: realLexicon, memory: nil,
                                                         typed: "つくつて", converted: "つくつて")
                    .likely.contains { $0.reading == "つくって" && $0.text == "作って" })
                #expect(ReadingCorrections.forConversion(lookup: realLookup, lexicon: realLexicon, memory: nil,
                                                         typed: "かつこう", converted: "かつこう")
                    .likely.contains { $0.reading == "がっこう" && $0.text == "学校" })
                #expect(!ReadingCorrections.forConversion(lookup: realLookup, lexicon: realLexicon, memory: nil,
                                                          typed: "ぱつこう", converted: "ぱつこう")
                    .likely.contains { $0.text == "学校" })
                #expect(realLookup.corrections(for: "たつこ", converted: "たつこ")
                    .likely.contains { $0.reading == "だっこ" && $0.text == "抱っこ" })
                #expect(realLookup.corrections(for: "きよう", converted: "器用")
                    .others.contains { $0.reading == "きょう" && $0.text == "今日" })
            }
        }
    }

    @Test func missingFilesAreFine() {
        let lookup = LookupDictionary(directory: URL(fileURLWithPath: "/nowhere"))
        #expect(lookup.extras(reading: "にほん", surfaces: ["日本"]).isEmpty)
        #expect(lookup.kanji(byRadicals: "ごんべん").isEmpty && lookup.completions(of: "he").isEmpty)
    }

    @Test func pages() {
        var pages = CandidatePages()
        pages.update(total: 250, selected: nil, isNew: true)
        #expect(pages.range == 0..<100 && !pages.hasPrevious && pages.hasNext)
        pages.turn(by: 1)
        pages.turn(by: 1)
        #expect(pages.range == 200..<250 && pages.hasPrevious && !pages.hasNext)
        pages.turn(by: 1)
        #expect(pages.first == 200)
        pages.update(total: 250, selected: 120, isNew: false) // 選んだ候補のページへ移る
        #expect(pages.range == 100..<200)
        pages.update(total: 3, selected: nil, isNew: true)
        #expect(pages.range == 0..<3 && !pages.hasNext && !pages.hasPrevious)
        pages.update(total: 0, selected: nil, isNew: true)
        #expect(pages.range.isEmpty)
    }
}
