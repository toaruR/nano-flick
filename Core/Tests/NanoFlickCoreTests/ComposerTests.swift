// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

/// 入力欄のまねごと。確定した文字と未確定の文字を分けて持つ。
@MainActor
final class FakeField: TextTarget {
    var text = "", marked = "", log: [String] = []
    var caret = 0
    var hasSelection = false
    /// 未確定を文脈に含めない入力欄。
    var hidesMarked = false
    /// 書き込み直後など、プロキシが空の文脈を返す。
    var reportsEmpty = false
    /// カーソルのある行だけを返す入力欄。
    var hidesOtherLines = false
    var textBefore: String {
        if reportsEmpty { return "" }
        let all = hidesMarked ? text : text + String(decoding: marked.utf16.prefix(caret), as: UTF16.self)
        return hidesOtherLines ? String(all.split(separator: "\n", omittingEmptySubsequences: false).last!) : all
    }
    var textAfter: String { after }
    var hasText: Bool { !reportsEmpty && !(text + marked + after).isEmpty }
    /// 遅れている間にたまった未確定。最初のものは、遅れ始めたときに届いていなかった分。
    private var late: [String]?
    func startsOvertaking() {
        late = [marked]
        marked = ""
    }
    func catchUp() {
        marked = late?.last ?? marked
        late = nil
    }
    func setMarked(_ text: String, caret: Int) {
        late?.append(text)
        if late == nil { marked = text }
        self.caret = caret
        log.append("mark \(text)")
    }
    func moveCaret(by offset: Int) { log.append("move \(offset)") }
    func insert(_ text: String) { self.text += text; marked = ""; log.append("insert \(text)") }
    func deleteBackward() { if marked.isEmpty { _ = text.popLast() } else { marked.removeLast() }; log.append("delete") }
    func unmark() { text += marked; marked = ""; log.append("unmark") }
    /// 確定した文字の `index` 文字目の後ろをたたいた。
    var after = ""
    func tap(_ index: Int) {
        let all = text + after
        (text, after) = (String(all.prefix(index)), String(all.dropFirst(index)))
    }
}

/// 読みを 2 文字ずつの文節に分ける。表記は読みを < > で囲んだもの。
final class FakeEditor: ClauseEditing {
    private var reading: [Character] = [], lengths: [Int] = []
    private(set) var isOpen = false

    private func clauses() -> [Clause] {
        var at = 0
        return lengths.map { length in
            defer { at += length }
            return Clause(length: length, text: "<" + String(reading[at..<at + length]) + ">")
        }
    }
    func openClauses(_ request: ConversionRequest, shown: String) -> [Clause]? {
        isOpen = true
        reading = Array(request.reading)
        lengths = stride(from: 0, to: reading.count, by: 2).map { min(2, reading.count - $0) }
        return clauses()
    }
    func resizeClause(_ index: Int, by delta: Int) -> [Clause]? {
        let before = lengths[..<index].reduce(0, +), length = lengths[index] + delta
        guard length > 0, before + length <= reading.count else { return nil }
        let rest = reading.count - before - length
        lengths = lengths[..<index] + [length] + (rest > 0 ? [rest] : [])
        return clauses()
    }
    func clauseOptions(_ index: Int) -> [String] { [clauses()[index].text, "別", "他"] }
    func allOptions(_ request: ConversionRequest, shown: String) -> [String] { ["日本", "弐本", "🗾"] }
    func closeClauses() { isOpen = false }
    /// 語にするか、`split` で決めた文節にする。
    var split: [String: [Clause]] = [:]
    /// 分けた結果を、`arrive` を呼ぶまで届けない。
    var isSlow = false
    private var late: [@MainActor () -> Void] = []
    @MainActor func arrive() {
        for work in late { work() }
        late = []
    }
    func splitClauses(_ request: ConversionRequest, shown: String, completion: @escaping @MainActor @Sendable ([Clause]) -> Void) {
        let result = split[request.reading] ?? [Clause(length: request.reading.count, text: shown)]
        MainActor.assumeIsolated { if isSlow { late.append { completion(result) } } else { completion(result) } }
    }
}

@MainActor
final class ComposerTests {
    private let editor = FakeEditor()
    private var lookup: LookupDictionary?
    private var lexicon: Lexicon?
    private var memory = ConversionMemory()
    private var links: PhraseLinks?
    private var field = FakeField()
    private var requests: [ConversionRequest] = []
    private var clock = 0.0
    private var isReady = true

    private func convert(_ reading: String) -> [String] {
        ["にほん": ["日本", "二本", "にほん"], "にほ": ["二歩"], "がっこう": ["学校"],
         "わたし": ["私", "渡し"], "わたしは": ["私は"], "わたしはに": ["私は二"]][reading] ?? ["<\(reading)>"]
    }

    private func makeComposer() -> Composer {
        Composer(target: field,
                 converter: .init(start: { [unowned self] in requests.append($0) },
                                  wait: { [unowned self] in isReady ? convert($0.reading) : nil }),
                 editor: isReady ? editor : nil, lookup: lookup, lexicon: lexicon, memory: memory, links: links,
                 now: { [unowned self] in clock }, after: { [unowned self] in waiting.append($1) })
    }
    /// 少しあとで行うこと。
    private var waiting: [@MainActor () -> Void] = []
    private func runNext() { if !waiting.isEmpty { waiting.removeFirst()() } }

    /// ⌫ を滑らせて、末尾の `text` を消す。
    private func erase(_ text: String, _ composer: Composer) {
        #expect(composer.erasable.hasSuffix(text))
        composer.beginErase()
        for count in 0...text.count { composer.slideErase(to: count) }
        composer.endErase(commits: true)
    }

    private func type(_ text: String, _ composer: Composer, answer: Bool = true) {
        for c in text {
            composer.type(c)
            if answer, let r = requests.last { composer.receive(convert(r.reading), for: r.id) }
        }
    }

    @Test func typedKanaIsVisibleBeforeTheResultArrives() {
        let composer = makeComposer()
        type("にほ", composer)
        #expect(field.marked == "二歩")
        composer.type("ん")
        #expect(field.marked == "二歩ん")
        composer.receive(convert("にほん"), for: requests.last!.id)
        #expect(field.marked == "日本")
        #expect(composer.candidates == ["日本", "二本", "にほん", "ニホン"])
    }

    @Test func lettersInTheReadingStayAsTyped() {
        #expect(Kana.keepingLiterals("きょうはABCを", in: ["今日はabcを", "今日はABCを", "きょうはABCを"])
            == ["今日はABCを", "きょうはABCを", "今日はabcを"])
        #expect(Kana.keepingLiterals("ごご3じ", in: ["午後三時"]) == ["ごご3じ", "午後三時"])
        #expect(Kana.keepingLiterals("1と2", in: ["2と1", "1と2"]) == ["1と2", "2と1"])
        #expect(Kana.keepingLiterals("きょうは、", in: ["今日は、", "きょうは、"]) == ["今日は、", "きょうは、"])
        #expect(Kana.keepingLiterals("ごご3じ", in: []) == [])
        let composer = makeComposer()
        composer.typeText("!") // 記号だけならそのまま入れる
        #expect(field.text == "!" && field.marked.isEmpty)
        type("きょうは", composer)
        composer.typeText("ABC")
        #expect(field.text == "!")
        composer.receive(["今日はabc", "今日はABC"], for: requests.last!.id)
        #expect(field.marked == "今日はABC")
        #expect(composer.candidates.prefix(2) == ["今日はABC", "今日はabc"])
    }

    @Test func aMonthStartingWithDigitsCanBeConvertedWithoutTheModel() throws {
        let composer = makeComposer()
        composer.typeText("1")
        composer.typeText("2")
        #expect(field.text.isEmpty && field.marked == "12")
        type("がつ", composer, answer: false)
        #expect(requests.last?.reading == "12がつ")
        composer.receive([], for: try #require(requests.last).id)
        #expect(composer.choices.first == "12月")
        composer.choose(try #require(composer.choices.firstIndex(of: "十二月")))
        #expect(field.text == "十二月" && field.marked.isEmpty)
    }

    @Test func leadingLettersCanBeCompletedOrCombinedWithKana() throws {
        lookup = makeLookup()
        let composer = makeComposer()
        composer.typeText("H")
        composer.typeText("e")
        composer.receive([], for: try #require(requests.last).id)
        #expect(field.marked == "He" && composer.choices.contains("Hello"))
        composer.type("を")
        #expect(requests.last?.reading == "Heを")
        #expect(field.text.isEmpty)
    }

    @Test func conversionOffersDictionaryCorrectionsForOmittedMarks() throws {
        let builtLexicon = try #require(makeLexicon([
            "がっこう": [("学校", 3000)],
            "つくっ": [("作っ", 3200)],
        ]))
        let index = try #require(ReadingIndex(data: ReadingIndex.buildData(lexicon: builtLexicon)))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ComposerIndex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        lexicon = builtLexicon
        lookup = LookupDictionary(directory: dir, lexicon: builtLexicon, readingIndex: index)

        let composer = makeComposer()
        type("つくつて", composer)
        #expect(field.marked == "<つくつて>")
        composer.space()
        #expect(field.marked == "作って")
        composer.enter()
        #expect(field.text == "作って")

        field.text = ""
        type("かつこう", composer)
        #expect(field.marked == "<かつこう>")
        composer.space()
        #expect(field.marked == "学校")
        composer.enter()
        #expect(field.text == "学校")

        field.text = ""
        type("ぱつこう", composer)
        #expect(!composer.candidates.contains("学校"))
    }

    @Test func conversionOffersLongLearnedCorrectionAndKeepsItsSource() throws {
        let typed = "ちゆつはちやつふす", reading = "ちゅっぱちゃっぷす", text = "チュッパチャップス"
        #expect(memory.wholeCorrections(for: typed).isEmpty)
        memory.learn(reading, as: text, insteadOf: text)

        let composer = makeComposer()
        type(typed, composer)
        #expect(field.marked == "<\(typed)>")
        composer.space()
        #expect(field.marked == text)
        let index = try #require(composer.choices.firstIndex(of: text))
        let learned = try #require(composer.learned(at: index))
        #expect(learned.words == [text])
        composer.forget(learned)
        #expect(!composer.candidates.contains(text))
    }

    @Test func forgottenMarksAreOfferedAsAnotherCandidate() {
        lookup = makeLookup()
        let composer = makeComposer()
        type("がつこう", composer)
        #expect(field.marked == "<がつこう>") // 最初の変換は変えない
        #expect(composer.candidates == ["<がつこう>", "学校", "がつこう", "ガツコウ"])
        composer.space()
        #expect(field.marked == "学校")
        composer.enter()
        #expect(field.text == "学校")
        // 直した読みで覚え、誤った読みの最初の候補にはしない
        #expect(memory.text(for: "がつこう") == nil)
        #expect(memory.entries.contains { $0.reading == "がっこう" && $0.text == "学校" })
        #expect(!memory.entries.contains { $0.reading == "がつこう" })
    }

    @Test func correctionOfAUsualWordComesAfterTheConversions() {
        lookup = makeLookup()
        let composer = makeComposer()
        type("きよう", composer, answer: false)
        composer.receive(["器用", "起用"], for: requests.last!.id)
        #expect(composer.candidates == ["器用", "起用", "今日", "きよう", "キヨウ"])
    }

    @Test func correctionThatIsAlreadyConvertedIsNotRepeated() {
        lookup = makeLookup()
        let composer = makeComposer()
        type("がつこう", composer, answer: false)
        composer.receive(["月光", "学校"], for: requests.last!.id)
        #expect(composer.candidates == ["月光", "学校", "がつこう", "ガツコウ"])
    }

    @Test func correctionAcrossClauseBoundariesKeepsTheRestOfTheSentence() {
        lookup = makeLookup()
        let kana = "きょうはがつこうにいく"
        editor.split[kana] = [
            Clause(length: 3, text: "今日"), Clause(length: 1, text: "は"),
            Clause(length: 2, text: "月"), Clause(length: 2, text: "光"),
            Clause(length: 1, text: "に"), Clause(length: 2, text: "行く")
        ]
        editor.isSlow = true
        let composer = makeComposer()
        type(kana, composer, answer: false)
        composer.receive(["今日は月光に行く"], for: requests.last!.id)
        #expect(!composer.candidates.contains("今日は学校に行く"))
        editor.arrive()
        #expect(Array(composer.candidates.prefix(2)) == ["今日は月光に行く", "今日は学校に行く"])
        composer.space()
        composer.enter()
        #expect(field.text == "今日は学校に行く")
        #expect(memory.entries.contains { $0.reading == "がっこう" && $0.text == "学校" })
    }

    @Test func delayedClauseCorrectionCannotReplaceCandidatesForNewReading() {
        lookup = makeLookup()
        let kana = "きょうはがつこうにいく"
        editor.split[kana] = [
            Clause(length: 4, text: "今日は"), Clause(length: 4, text: "月光"),
            Clause(length: 3, text: "に行く")
        ]
        editor.isSlow = true
        let composer = makeComposer()
        type(kana, composer, answer: false)
        composer.receive(["今日は月光に行く"], for: requests.last!.id)
        type("よ", composer, answer: false)
        editor.arrive()
        #expect(!composer.candidates.contains("今日は学校に行く"))
    }

    @Test func dictionaryCorrectionInTheMiddleDoesNotRequireLearning() {
        if let root = ProcessInfo.processInfo.environment["NANO_FLICK_TEST_DICTIONARIES"] {
            let dir = URL(fileURLWithPath: root, isDirectory: true)
            let modelLexicon = dir.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("model/lexicon.dict")
            lexicon = Lexicon(url: modelLexicon)
            lookup = LookupDictionary(directory: dir, lexicon: lexicon)
        } else {
            lookup = makeLookup(extraCorrections: ["たつこ\tだっこ\t抱っこ\t"])
        }
        let kana = "こどもをたつこする", converted = "子供を達子する"
        editor.split[kana] = [
            Clause(length: 3, text: "子供"), Clause(length: 1, text: "を"),
            Clause(length: 2, text: "達"), Clause(length: 1, text: "子"),
            Clause(length: 2, text: "する")
        ]
        #expect(memory.isEmpty)
        let composer = makeComposer()
        type(kana, composer, answer: false)
        composer.receive([converted], for: requests.last!.id)
        #expect(Array(composer.candidates.prefix(2)) == [converted, "子供を抱っこする"])
        #expect(memory.isEmpty)
    }

    @Test func learnedWordWithMissingMarksIsOfferedInTheMiddleOfASentence() throws {
        let kana = "こどもをたつこする", converted = "子供を立つ子する"
        let corrected = "子供を抱っこする"
        editor.split[kana] = [
            Clause(length: 3, text: "子供"), Clause(length: 1, text: "を"),
            Clause(length: 2, text: "立つ"), Clause(length: 1, text: "子"),
            Clause(length: 2, text: "する")
        ]
        memory.use("だっこ", as: "抱っこ", clauses: [])
        let composer = makeComposer()
        type(kana, composer, answer: false)
        composer.receive([converted], for: requests.last!.id)
        #expect(Array(composer.candidates.prefix(2)) == [converted, corrected])
        let learned = try #require(composer.learned(at: 1))
        composer.forget(learned)
        #expect(!composer.candidates.contains(corrected))
        #expect(memory.known("だっこ", "抱っこ").isEmpty)
    }

    @Test func focusedClauseOffersTheCorrectionWithItsParticle() throws {
        lookup = makeLookup()
        let composer = makeComposer()
        type("きようはたつこ", composer, answer: false)
        composer.receive(["起用は田子"], for: requests.last!.id)
        composer.moveCursor(by: -1)
        composer.moveCursor(by: -2)
        #expect(composer.clauses.first?.length == 4)
        let correction = try #require(composer.choices.firstIndex(of: "今日は"))
        composer.choose(correction)
        composer.commit()
        #expect(field.text.hasPrefix("今日は"))
        #expect(memory.known("きょうは", "今日は").count == 1)
        #expect(memory.known("きようは", "今日は").isEmpty)
    }

    @Test func twoAlignedMarkCorrectionsCanBeCombined() {
        lookup = makeLookup(extraCorrections: ["たつこ\tだっこ\t抱っこ\t"])
        openLexicon()
        let kana = "きようはたつこ"
        let converted = "器用は達子"
        editor.split[kana] = [Clause(length: 3, text: "器用"), Clause(length: 1, text: "は"),
                              Clause(length: 2, text: "達"), Clause(length: 1, text: "子")]
        let composer = makeComposer()
        composer.type("き", near: NearKana("に", weight: 0.4))
        composer.type("よ", near: NearKana("ろ", weight: 0.4))
        type("うはたつこ", composer, answer: false)
        composer.receive([converted], for: requests.last!.id)
        #expect(Array(composer.candidates.prefix(2)) == [converted, "今日は抱っこ"])
        #expect(!composer.candidates.contains("きろうは抱っこ"))
        #expect(!composer.candidates.contains("にようは抱っこ"))
    }

    @Test func correctionInTheMiddleReturnsWithTheWholeReading() throws {
        lookup = makeLookup(extraCorrections: ["たつこ\tだっこ\t抱っこ\t"])
        let kana = "きようはたつこ", converted = "器用は達子"
        editor.split[kana] = [Clause(length: 3, text: "器用"), Clause(length: 1, text: "は"),
                              Clause(length: 2, text: "達"), Clause(length: 1, text: "子")]
        let composer = makeComposer()
        type(kana, composer, answer: false)
        composer.receive([converted], for: requests.last!.id)
        #expect(composer.candidates.contains("今日は抱っこ"))
        composer.moveCursor(by: -1)
        #expect(composer.clauses.count == 2 && !composer.choices.contains("今日は抱っこ"))
        composer.moveCursor(by: 1)
        #expect(composer.clauses.count == 1)
        composer.choose(try #require(composer.choices.firstIndex(of: "今日は抱っこ")))
        composer.commit()
        #expect(field.text == "今日は抱っこ")
        #expect(memory.known("きょうはだっこ", "今日は抱っこ").count == 1)

        // 覚えたあとは予測として出る。全文に戻しても残す
        type(kana, composer, answer: false)
        composer.receive([converted], for: requests.last!.id)
        #expect(composer.candidates.contains("今日は抱っこ"))
        composer.moveCursor(by: -1)
        composer.moveCursor(by: 1)
        #expect(composer.choices.contains("今日は抱っこ"))
    }

    @Test func forgottenWordDoesNotReturnWithTheWholeReading() {
        let kana = "こどもをたつこ"
        editor.split[kana] = [Clause(length: 4, text: "子供を"), Clause(length: 2, text: "立つ"), Clause(length: 1, text: "子")]
        memory.use("だっこ", as: "抱っこ", clauses: [])
        let composer = makeComposer()
        type(kana, composer, answer: false)
        composer.receive(["子供を立つ子"], for: requests.last!.id)
        composer.moveCursor(by: -1)
        composer.moveCursor(by: 1)
        #expect(composer.choices.contains("子供を抱っこ"))
        composer.forget(LearnedCandidate(text: "抱っこ", source: .words(memory.known("だっこ", "抱っこ"))))
        #expect(!composer.choices.contains("子供を抱っこ"))
    }

    /// 隣のキーのかなを添えて 1 字打つ。
    private func type(_ c: Character, near: Character, _ weight: Double, _ composer: Composer) {
        composer.type(c, near: NearKana(near, weight: weight))
        composer.receive(convert(requests.last!.reading), for: requests.last!.id)
    }
    private func openLexicon() {
        lexicon = makeLexicon(["にほん": [("日本", 2000)], "にのん": [("荷飲ん", 9000)], "かき": [("柿", 3000)], "あき": [("秋", 2500)], "さき": [("先", 2500)], "たき": [("滝", 2500)], "なき": [("亡き", 2500)]])
    }

    @Test func adjacentKeyIsNeverUsedForAReadingCorrection() {
        openLexicon()
        memory.learn("にほん", as: "弐本", insteadOf: "日本")
        let composer = makeComposer()
        type("に", composer)
        type("の", near: "ほ", 0.3, composer)
        type("ん", composer)
        #expect(requests.last!.reading == "にのん")
        #expect(composer.candidates == ["<にのん>", "にのん", "ニノン"])
    }

    /// 学習から出たその候補を消す。
    private func forget(_ text: String, _ composer: Composer) {
        let learned = composer.choices.firstIndex(of: text).flatMap { composer.learned(at: $0) }
        #expect(learned != nil)
        if let learned { composer.forget(learned) }
    }

    @Test func chosenWordCanBeForgotten() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.choose(1)
        type("にほん", composer)
        #expect(composer.candidates == ["二本", "日本", "にほん", "ニホン"])
        #expect(composer.learned(at: 1) == nil && composer.learned(at: 9) == nil)
        composer.space() // 選んでいる間に消しても、最初の変換に戻る
        forget("二本", composer)
        #expect(memory.isEmpty)
        #expect(composer.candidates == ["日本", "二本", "にほん", "ニホン"])
        #expect(composer.selected == nil && field.marked == "日本")
        composer.enter()
        #expect(field.text == "二本日本")
    }

    @Test func predictionCanBeForgottenAfterAParticle() {
        memory.learn("がくしゅうもじれつ", as: "学習文字列", insteadOf: "学習文字列", isSentence: false)
        let composer = makeComposer()
        type("これはがく", composer, answer: false)
        composer.receive(["これは学"], for: requests.last!.id)
        let index = composer.candidates.firstIndex(of: "これは学習文字列")!
        #expect(composer.learned(at: index)?.words == ["学習文字列"])
        #expect(composer.learned(at: 0) == nil)
        forget("これは学習文字列", composer)
        #expect(!composer.candidates.contains("これは学習文字列") && memory.isEmpty)
        #expect(field.marked == "これは学")
    }

    @Test func wordUsedInsideASentenceCanBeForgotten() {
        memory.learn("わたし", as: "わたし", insteadOf: "私")
        let composer = makeComposer()
        type("わたしは", composer)
        #expect(field.marked == "わたしは")
        #expect(composer.learned(at: 0)?.words == ["わたし"])
        forget("わたしは", composer)
        #expect(field.marked == "私は" && memory.isEmpty)
    }

    @Test func correctedWordCanBeForgotten() throws {
        lookup = makeLookup(extraCorrections: ["たつこ\tだっこ\t抱っこ\t"])
        memory.learn("だっこ", as: "だっ子", insteadOf: "抱っこ")
        editor.split["たつこする"] = [Clause(length: 3, text: "田子"), Clause(length: 2, text: "する")]
        let composer = makeComposer()
        type("たつこする", composer, answer: false)
        composer.receive(["田子する"], for: requests.last!.id)
        let learnedIndex = try #require(composer.candidates.firstIndex(of: "だっ子する"))
        #expect(composer.learned(at: learnedIndex)?.words == ["だっ子"])
        forget("だっ子する", composer)
        #expect(!composer.candidates.contains("だっ子する"))
        let dictionaryIndex = try #require(composer.candidates.firstIndex(of: "抱っこする"))
        #expect(composer.learned(at: dictionaryIndex) == nil)
    }

    @Test func registeredWordStaysWhenItsMemoryIsForgotten() {
        let composer = makeComposer()
        composer.dictionary.add(.init(reading: "にほん", text: "ニッポン")!)
        type("にほん", composer)
        #expect(composer.learned(at: 1) == nil)
        composer.choose(1)
        type("にほん", composer)
        #expect(composer.candidates[0] == "ニッポン")
        forget("ニッポン", composer)
        #expect(composer.candidates[0] == "日本" && composer.candidates[1] == "ニッポン")
    }

    @Test func clauseWordCanBeForgotten() {
        memory.learn("にほ", as: "二歩", insteadOf: "<にほ>")
        let composer = makeComposer()
        type("にほん", composer)
        composer.moveCursor(by: -1) // <にほ><ん>
        #expect(composer.clause == 0 && composer.learned(at: 0) == nil)
        forget("二歩", composer)
        #expect(composer.clause == 0 && !composer.choices.contains("二歩") && memory.isEmpty)
    }

    @Test func allCandidatesStayOpenAfterForgetting() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.choose(1)
        type("にほん", composer)
        composer.loadAll()
        #expect(composer.candidates.contains("弐本"))
        forget("二本", composer)
        #expect(composer.candidates.contains("弐本") && composer.candidates[0] == "日本")
    }

    @Test func nextPhraseCanBeForgotten() {
        links = PhraseLinks()
        let composer = makeComposer()
        for text in ["にほん", "がっこう"] { type(text, composer); composer.enter() }
        composer.insertDirectly("A")
        composer.delete()
        type("にほん", composer)
        composer.enter()
        #expect(composer.choices == ["学校"])
        forget("学校", composer)
        #expect(composer.choices.isEmpty && links!.isEmpty)
        #expect(!memory.known("がっこう", "学校").isEmpty) // 語の記憶は残る
    }

    @Test func oldResultIsIgnored() {
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        composer.receive(["古い"], for: requests[0].id)
        #expect(field.marked == "にほん")
    }

    @Test func enterWaitsForTheResultAndCommitsOnce() {
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        composer.enter()
        #expect(field.text == "日本")
        #expect(!composer.isComposing)
        #expect(field.log.filter { $0.hasPrefix("insert") } == ["insert 日本"])
        composer.receive(["遅れた結果"], for: requests.last!.id)
        #expect(field.text + field.marked == "日本")
        composer.enter()
        #expect(field.text == "日本\n")
    }

    @Test func spaceCyclesCandidatesAndDeleteGoesBack() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.space()
        #expect(field.marked == "二本")
        composer.delete()
        #expect(field.marked == "日本")
        #expect(composer.selected == nil)
        for _ in 0..<3 { composer.space() }
        #expect(field.marked == "ニホン")
        composer.space()
        #expect(field.marked == "日本")
    }

    @Test func typingAfterChoosingCommitsAndPassesTheContext() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.space()
        composer.type("に")
        #expect(field.text == "二本")
        #expect(field.marked == "に")
        #expect(requests.last?.context == "二本")
        #expect(requests.last?.reading == "に")
    }

    @Test func chooseCommitsThatCandidate() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.choose(1)
        #expect(field.text == "二本")
        composer.choose(0)
        #expect(field.text == "二本")
    }

    @Test func chosenCandidateComesFirstNextTime() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.space()
        composer.enter()
        type("にほん", composer)
        #expect(composer.candidates == ["二本", "日本", "にほん", "ニホン"])
        composer.choose(1) // 選び直したほうを覚える
        type("にほん", composer)
        #expect(field.marked == "日本")
    }

    @Test func kanaIsRememberedAndKeptInsideSentences() {
        let composer = makeComposer()
        type("わたし", composer)
        composer.choose(composer.candidates.firstIndex(of: "わたし")!)
        type("わたし", composer)
        #expect(field.marked == "わたし")
        type("は", composer)
        #expect(field.marked == "わたしは")
        type("に", composer)
        #expect(field.marked == "わたしは二")
        composer.delete()
        composer.choose(composer.candidates.firstIndex(of: "私は")!) // 漢字に戻す
        type("わたしは", composer)
        #expect(field.marked == "私は")
        composer.commit()
        type("わたしはに", composer)
        #expect(field.marked == "私は二")
    }

    @Test func onlyExplicitChoicesAreRemembered() {
        lookup = makeLookup()
        let composer = makeComposer()
        type("にほん", composer)
        composer.enter()
        type("にほん", composer)
        composer.space()
        composer.delete() // 選ぶのをやめた
        composer.enter()
        type("にほん", composer)
        composer.choose(composer.candidates.firstIndex(of: "Japan")!)
        type("にほ", composer)
        composer.type("ん")
        composer.choose(1) // 「にほ」の候補
        #expect(memory.text(for: "にほん") == nil && memory.text(for: "にほ") == nil)
        #expect(memory.entries.map(\.text) == ["日本"]) // 予測のためにだけ覚える
    }

    @Test func usedWordsAreOfferedBeforeTheReadingIsFinished() {
        let composer = makeComposer()
        type("がっこう", composer)
        composer.enter()
        type("が", composer) // 語は 1 文字目から
        #expect(field.marked == "<が>") // 打っている間の表示は変えない
        #expect(composer.candidates[1] == "学校")
        composer.space() // 「変換」は予測を飛ばす
        #expect(field.marked == "が")
        composer.delete()
        composer.choose(1)
        #expect(field.text == "学校学校")
        #expect(memory.text(for: "が") == nil && memory.entries.count == 1)
    }

    @Test func kanaCommittedFromTheReadingIsOfferedLater() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.editReading()
        composer.enter()
        #expect(field.text == "にほん")
        type("に", composer)
        #expect(composer.candidates[1] == "にほん")
        composer.commit()
        type("にほん", composer)
        #expect(field.marked == "日本") // 最初の候補は変えない
    }

    @Test func sentencesAreOfferedFromTheThirdKana() {
        editor.split["わたしはに"] = [Clause(length: 3, text: "私"), Clause(length: 1, text: "は"), Clause(length: 1, text: "二")]
        let composer = makeComposer()
        type("わたしはに", composer)
        composer.enter()
        type("わ", composer)
        #expect(composer.candidates[1...2] == ["私は", "私"]) // 文節と語は 1 文字目から
        #expect(!composer.candidates.contains("私は二"))
        type("た", composer)
        #expect(!composer.candidates.contains("私は二"))
        type("し", composer)
        #expect(composer.candidates.contains("私は二"))
    }

    @Test func finishedWordsAreNotOfferedTwice() {
        let composer = makeComposer()
        type("がっこう", composer)
        composer.enter()
        type("がっこう", composer)
        #expect(composer.candidates.filter { $0 == "学校" }.count == 1)
        composer.loadAll()
        #expect(composer.candidates[0] == "学校")
    }

    @Test func wordChosenWhileWaitingIsNotRemembered() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.type("に")
        composer.choose(0) // 「にほん」の候補
        #expect(field.text == "日本")
        #expect(memory.entries.isEmpty)
    }

    @Test func choiceSentWithoutEnterIsRemembered() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.space()
        composer.abandon()
        type("にほん", composer)
        #expect(field.marked == "二本")
    }

    @Test func clauseChoicesAreRemembered() {
        let composer = makeComposer()
        type("にほんがすき", composer)
        composer.moveClause(by: 1)
        composer.choose(1)
        composer.moveClause(by: -1)
        composer.enter() // 先頭の文節だけを確定
        composer.commit()
        #expect(memory.text(for: "にほ") == "別")
        type("にほんがすき", composer)
        composer.moveClause(by: 1)
        #expect(composer.choices.prefix(2) == ["<にほ>", "別"])
        composer.space()
        composer.commit()
        type("にほんがすき", composer)
        #expect(field.marked == "別<んが><すき>")
    }

    @Test func deleteToEmptyLeavesNothing() {
        let composer = makeComposer()
        type("にほ", composer)
        composer.delete()
        #expect(field.marked == "<に>")
        composer.delete()
        #expect(field.text + field.marked == "")
        #expect(!composer.isComposing)
    }

    @Test func eraseRemovesTheChosenEndOfTheField() {
        let composer = makeComposer()
        field.text = "金曜に会う👨‍👩‍👧"
        #expect(composer.erasable == field.text)
        erase("会う👨‍👩‍👧", composer)
        #expect(field.text == "金曜に")
        #expect(composer.erasable == "金曜に")
        erase("", composer)
        #expect(field.text == "金曜に")
    }

    @Test func erasedTextFollowsTheFingerAndComesBack() {
        let composer = makeComposer()
        field.text = "金曜に会う👨‍👩‍👧"
        composer.beginErase()
        for (count, left) in [(1, "金曜に会う"), (3, "金曜に"), (2, "金曜に会"), (99, ""), (4, "金曜"), (0, "金曜に会う👨‍👩‍👧")] {
            composer.slideErase(to: count)
            #expect(field.text == left)
            clock += 1
            #expect(!composer.dropIfLost())
        }
        composer.slideErase(to: 2)
        composer.endErase(commits: false)
        #expect(field.text == "金曜に会う👨‍👩‍👧" && composer.erasure == nil)
    }

    @Test func eraseStopsWhenTheFieldHasChanged() {
        let composer = makeComposer()
        field.text = "送った文"
        composer.beginErase()
        composer.slideErase(to: 1)
        clock += 1
        field.tap(1) // 選んでいる間にカーソルが動いた
        composer.slideErase(to: 0)
        composer.endErase(commits: true)
        #expect(field.text == "送" && field.after == "った" && composer.erasure == nil)
        for reading in ["", "にほん"] {
            field = FakeField()
            field.text = "前の文"
            let other = makeComposer()
            type(reading, other)
            other.beginErase()
            other.slideErase(to: 1)
            other.dropIfLost()
            (field.text, field.marked) = ("", "") // 送信で空になった
            other.slideErase(to: 0)
            other.endErase(commits: true)
            #expect(field.text + field.marked == "" && !other.isComposing)
        }
    }

    @Test func eraseWaitsForTheReleaseWhenTextIsSelected() {
        let composer = makeComposer()
        field.text = "金曜に"
        field.hasSelection = true
        composer.beginErase()
        composer.slideErase(to: 2)
        #expect(field.text == "金曜に" && composer.erasure?.count == 2)
        composer.endErase(commits: true)
        #expect(field.text == "金")
    }

    @Test func erasingTheReadingFollowsTheFinger() {
        for reports in [false, true] {
            field = FakeField()
            field.hidesMarked = reports
            let composer = makeComposer()
            type("わたしは", composer)
            composer.beginErase()
            for (count, left) in [(1, "わたし"), (3, "わ"), (4, ""), (2, "わた"), (0, "私は")] {
                composer.slideErase(to: count)
                #expect(field.marked == left)
                field.reportsEmpty = true // 書き込んだ直後は、まだ空に見える
                if count == 2 || left.isEmpty { #expect(!composer.dropIfLost()) }
                field.reportsEmpty = false
                clock += 1
                #expect(!composer.dropIfLost())
                composer.releaseMark()
                #expect(field.text == "" && field.marked == left)
            }
            composer.slideErase(to: 1)
            composer.endErase(commits: true)
            #expect(field.marked == "私" && String(composer.reading) == "わたし")
        }
    }

    @Test func aResultArrivingWhileErasingWaits() {
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        composer.beginErase()
        composer.slideErase(to: 1)
        let late = requests.last!
        composer.receive(convert("にほん"), for: late.id)
        #expect(field.marked == "にほ")
        composer.slideErase(to: 0)
        composer.endErase(commits: true)
        composer.receive(convert("にほん"), for: requests.last!.id)
        #expect(requests.last!.id != late.id && field.marked == "日本")
    }

    @Test func leavingTheFieldWhileErasingPutsTheTextBack() {
        let composer = makeComposer()
        field.text = "前"
        type("にほん", composer)
        composer.beginErase()
        composer.slideErase(to: 2)
        composer.abandon()
        #expect(field.text == "前日本" && field.marked == "" && composer.erasure == nil)
        composer.beginErase()
        composer.slideErase(to: 2)
        composer.abandon()
        #expect(field.text == "前日本")
    }

    @Test func eraseShortensTheReadingWhileComposing() {
        let composer = makeComposer()
        field.text = "前"
        type("わたしは", composer)
        #expect(composer.erasable == "わたしは")
        erase("は", composer)
        #expect(field.text == "前" && field.marked == "私")
        type("は", composer)
        composer.space() // 候補を選んでいても、読みから消す
        erase("しは", composer)
        #expect(composer.selected == nil && String(composer.reading) == "わた")
        erase("わた", composer)
        #expect(field.text == "前" && field.marked == "" && !composer.isComposing)
        #expect(composer.erasable == "前")
    }

    @Test func eraseLeavesClauses() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.moveClause(by: -1)
        erase("ん", composer)
        #expect(field.marked == "二歩" && composer.clause == nil && !editor.isOpen)
    }

    @Test func eraseWhileCorrectingTheReadingStopsAtTheCaret() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.editReading()
        composer.placeReadingCaret(2)
        #expect(composer.erasable == "にほ")
        erase("ほ", composer)
        #expect(field.marked == "にん" && composer.readingCaret == 1)
        composer.placeReadingCaret(2)
        erase("にん", composer)
        #expect(field.marked == "" && !composer.isComposing)
    }

    @Test func eraseAfterTheMarkIsReleasedLeavesNothingBehind() {
        for steps in 0...1 {
            field = FakeField()
            field.text = "前"
            waiting = []
            let composer = makeComposer()
            type("にほん", composer)
            clock += 1
            composer.releaseMark()
            for _ in 0..<steps { runNext() }
            erase("ほん", composer)
            #expect(field.text == "前" && field.marked == "<に>")
        }
    }

    @Test func modifyKeyChangesTheReadingInOneStep() {
        let composer = makeComposer()
        type("か", composer)
        field.log = []
        composer.modifyLast()
        #expect(composer.reading == ["が"])
        #expect(field.log == ["mark <が>"])
        type("つ", composer)
        composer.modifyLast()
        type("こう", composer)
        #expect(field.marked == "学校")
    }

    @Test func modifyKeyEditsCommittedText() {
        let composer = makeComposer()
        field.text = "は"
        composer.modifyLast()
        composer.modifyLast()
        #expect(field.text == "ぱ")
        composer.modifyLast()
        #expect(field.text == "は")
    }

    @Test func markFlicksAddTheMarkDirectly() throws {
        let key = try #require(Layouts.keys(.kana, needsGlobe: false, isComposing: false, enterLabel: "改行")
            .first { $0.action == .modifyKana })
        #expect(key.action(for: .left) == .markKana(.dakuten))
        #expect(key.action(for: .right) == .markKana(.handakuten))
        #expect(key.action(for: .up) == nil)
        #expect(key.preview(for: .left) + key.preview(for: .right) == "゛゜")

        func add(_ mark: KanaMark, _ text: String) -> String { String(text.map { Kana.adding(mark, to: $0) ?? "×" }) }
        #expect(add(.dakuten, "うかつっはぱがあやん") == "ゔがづづばば××××")
        #expect(add(.handakuten, "はばへぱかつ") == "ぱぱぺ×××")
    }

    @Test func markFlicksChangeTheReadingAndCommittedText() {
        let composer = makeComposer()
        type("は", composer)
        composer.modifyLast(.handakuten)
        #expect(composer.reading == ["ぱ"])
        composer.modifyLast(.dakuten)
        #expect(composer.reading == ["ば"])
        field.log = []
        composer.modifyLast(.dakuten) // もう付いている
        #expect(composer.reading == ["ば"])
        #expect(field.log.isEmpty)

        let other = makeComposer()
        field.marked = ""
        field.text = "つ"
        other.modifyLast(.handakuten) // 付かない字は変えない
        #expect(field.text == "つ")
        other.modifyLast(.dakuten)
        #expect(field.text == "づ")
    }

    @Test func symbolsJoinTheReadingOnlyWhileComposing() {
        let composer = makeComposer()
        type("。", composer)
        #expect(field.text == "。")
        #expect(!composer.isComposing)
        type("に。", composer)
        #expect(String(composer.reading) == "に。")
    }

    @Test func latinTextIsInsertedTogetherWithTheWord() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.insertDirectly("a")
        #expect(field.log.last == "insert 日本a")
        #expect(field.text == "日本a")
    }

    @Test func withoutTheEngineKanaStillWorks() {
        isReady = false
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        composer.space()
        #expect(field.marked == "ニホン")
        composer.enter()
        #expect(field.text == "ニホン")
    }

    @Test func readyEngineConvertsWhatWasTypedBefore() {
        isReady = false
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        isReady = true
        composer.converterReady()
        composer.receive(convert("にほん"), for: requests.last!.id)
        #expect(field.marked == "日本")
    }

    @Test func tooLongReadingIsCommittedAndContinues() {
        let composer = makeComposer()
        type(String(repeating: "あ", count: 81), composer)
        #expect(composer.reading.count == 1)
        #expect(field.text == "<" + String(repeating: "あ", count: 80) + ">")
    }

    @Test func leftArrowShrinksTheWholeThenTheClause() {
        let composer = makeComposer()
        type("にほんがすき", composer)
        composer.moveCursor(by: -1)
        #expect(field.marked == "<にほんがす><き>")
        #expect(field.caret == "<にほんがす>".utf16.count)
        composer.moveCursor(by: -1)
        #expect(field.marked == "<にほんが><すき>")
        composer.moveCursor(by: 1)
        #expect(field.marked == "<にほんがす><き>")
        #expect(composer.choices == ["<にほんがす>", "別", "他"])
        #expect(composer.chosen == 0)
    }

    @Test func rightArrowGrowsTheFirstClause() {
        let composer = makeComposer()
        type("にほんがすき", composer)
        composer.moveCursor(by: 1)
        #expect(field.marked == "<にほん><がすき>")
    }

    @Test func oneKanaCannotBeSplit() {
        let composer = makeComposer()
        type("き", composer)
        composer.moveCursor(by: -1)
        #expect(field.marked == "<き>")
        composer.enter()
        #expect(field.text == "<き>")
    }

    @Test func enterCommitsThroughTheClauseAndKeepsTheRest() {
        let composer = makeComposer()
        type("にほんがすき", composer)
        composer.moveClause(by: 1)
        composer.choose(1) // 「にほ」を替えて次へ
        #expect(field.marked == "別<んが><すき>")
        #expect(composer.clause == 1)
        composer.space()
        #expect(field.marked == "別別<すき>")
        composer.enter()
        #expect(field.text == "別別")
        #expect(field.marked == "<すき>")
        #expect(composer.isComposing && composer.clause == nil && !editor.isOpen)
        #expect(requests.last?.context == "別別")
        #expect(requests.last?.reading == "すき")
        composer.enter()
        #expect(field.text == "別別<すき>")
    }

    @Test func resizingKeepsEarlierChoices() {
        let composer = makeComposer()
        type("にほんがすき", composer)
        composer.moveClause(by: 1)
        composer.choose(2)
        composer.moveCursor(by: 1)
        #expect(field.marked == "他<んがす><き>")
        composer.moveClause(by: -5)
        #expect(composer.clause == 0)
        composer.moveClause(by: 9)
        #expect(composer.clause == 2)
        composer.enter()
        #expect(field.text == "他<んがす><き>")
    }

    @Test func choosingTheLastClauseCommitsTheWholeSentence() {
        let composer = makeComposer()
        type("にほんがすき", composer)
        composer.moveClause(by: 1)
        composer.choose(1)
        #expect(field.text.isEmpty && composer.clause == 1)
        composer.choose(0)
        #expect(field.text.isEmpty && composer.clause == 2)
        composer.choose(2)
        #expect(field.text == "別<んが>他")
        #expect(field.marked.isEmpty && !composer.isComposing && !editor.isOpen)
        #expect(memory.text(for: "にほ") == "別")
        #expect(memory.text(for: "すき") == "他")
    }

    @Test func deleteLeavesClausesAndTypingCommitsThem() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.moveClause(by: -1)
        #expect(composer.clause == 1)
        composer.delete()
        #expect(field.marked == "日本")
        #expect(composer.clause == nil && !editor.isOpen)
        composer.moveClause(by: 1)
        composer.type("に")
        #expect(field.text == "<にほ><ん>")
        #expect(field.marked == "に")
    }

    @Test func caretInsideTheClausesIsNotMistakenForLost() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.moveClause(by: 1)
        clock = 1
        #expect(!composer.dropIfLost())
        field.marked = ""
        #expect(composer.dropIfLost())
    }

    @Test(arguments: [false, true]) func readingIsCorrectedInTheMiddle(hidesMarked: Bool) {
        field.hidesMarked = hidesMarked
        let composer = makeComposer()
        type("にん", composer)
        composer.editReading()
        #expect(field.marked == "にん" && field.caret == 2 && composer.choices.isEmpty)
        composer.moveCursor(by: -1)
        clock = 5
        #expect(!composer.dropIfLost())
        composer.type("は")
        #expect(field.marked == "にはん" && field.caret == 2)
        composer.modifyLast()
        #expect(field.marked == "にばん")
        composer.delete()
        composer.type("ほ")
        composer.space()
        #expect(field.marked == "日本" && composer.readingCaret == nil && composer.selected == nil)
        composer.enter()
        #expect(field.text == "日本")
    }

    @Test func slidingTheReadingKeyMovesTheCaret() {
        let composer = makeComposer()
        type("にほ", composer)
        composer.moveReadingCaret(by: -1)
        #expect(field.marked == "にほ" && field.caret == 1 && composer.readingCaret == 1 && composer.choices.isEmpty)
        composer.moveReadingCaret(by: -5)
        #expect(composer.readingCaret == 0)
        composer.moveReadingCaret(by: 9)
        #expect(composer.readingCaret == 2 && field.caret == 2)
        composer.enter()
        #expect(field.text == "にほ")
        // 未確定がなければ、入力欄のカーソルを動かす
        composer.moveReadingCaret(by: -1)
        #expect(field.log.last == "move -1" && field.text == "にほ" && !composer.isComposing)
    }

    @Test func slidingTheReadingKeyLeavesTheClauses() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.space()
        composer.moveReadingCaret(by: -1)
        #expect(field.marked == "にほん" && composer.readingCaret == 2 && composer.selected == nil && composer.clause == nil)
    }

    @Test(arguments: [false, true]) func caretAtTheStartOfTheReadingKeepsTheComposition(hidesMarked: Bool) {
        field.hidesMarked = hidesMarked
        let composer = makeComposer()
        type("にほ", composer)
        clock = 1
        composer.dropIfLost()
        composer.editReading()
        composer.placeReadingCaret(0)
        clock = 2
        #expect(!composer.dropIfLost() && composer.isComposing)
        // 送信などで本当に消えたら忘れる
        field.marked = ""
        #expect(composer.dropIfLost() && !composer.isComposing)
    }

    @Test func fieldThatReportsAnOldCaretKeepsTheComposition() {
        let composer = makeComposer()
        type("にほ", composer)
        clock = 1
        composer.dropIfLost()
        composer.editReading()
        composer.placeReadingCaret(1)
        field.caret = 2
        clock = 2
        #expect(!composer.dropIfLost() && composer.isComposing)
    }

    @Test func readingHiddenByATapComesBack() {
        let composer = makeComposer()
        type("にほ", composer)
        clock = 1
        let shown = field.marked
        field.marked = ""
        composer.restoreReading()
        #expect(field.marked == "") // ふだんの変換中は入れ直さない
        field.marked = shown
        composer.editReading()
        composer.placeReadingCaret(1)
        field.marked = ""
        composer.restoreReading()
        #expect(field.marked == "") // 打った直後は待つ
        clock = 2
        composer.restoreReading()
        #expect(field.marked == "にほ" && field.caret == 1)
    }

    /// 打ってから手を止め、印が外れるまで待つ。
    private func pause(_ composer: Composer) {
        clock += 1
        composer.dropIfLost()
        composer.releaseMark()
        runNext()
        clock += 0.1
        composer.dropIfLost()
    }

    /// 空白を付けて 1 回で確定し、別の瞬間に空白を消す。分けて頼むと、順番が入れ替わったり、間の送信で文字が残ったりする。
    @Test func releasedTextIsRewrittenAtOnce() {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        field.log = []
        composer.releaseMark()
        #expect(field.log == ["mark ", "insert 日本 "])
        #expect(field.text == "日本 ")
        composer.dropIfLost()
        #expect(composer.isComposing)
        runNext()
        #expect(field.log == ["mark ", "insert 日本 ", "delete"] && field.text == "日本" && composer.isComposing)
    }

    /// アプリが遅れていると、iOS は確定と削除を先に行い、未確定をあとから入れる。それでも文字が重ならない。
    @Test func releaseSurvivesWritesThatOvertakeTheMark() {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        field.startsOvertaking()
        composer.releaseMark()
        field.catchUp()
        #expect(field.text == "日本 " && field.marked == "")
        runNext()
        #expect(field.text == "日本" && composer.isComposing)
    }

    /// 送信で欄が空になるのと同時に印を外すと、iOS は送った文字を欄に戻す。空になったと知らせが来たら、戻った分を消す。
    @Test(arguments: [0, 1]) func textReturnedBySendingDuringTheReleaseIsErased(steps: Int) {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        for _ in 0..<steps { runNext() }
        field.reportsEmpty = true
        clock += 0.03
        composer.dropIfLost(isNotified: true)
        #expect(!composer.isComposing)
        while !waiting.isEmpty { runNext() }
        #expect(field.text == "")
    }

    /// 文のある別の欄へ移ったときも、初めは空だと知らせが来る。あとから文が見えたら、何も消さない。
    @Test(arguments: [0, 1]) func textOfAnotherFieldIsKeptAfterTheRelease(steps: Int) {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        for _ in 0..<steps { runNext() }
        field.reportsEmpty = true
        clock += 0.03
        composer.dropIfLost(isNotified: true)
        field.text = "大事な文章"
        field.reportsEmpty = false
        while !waiting.isEmpty { runNext() }
        #expect(field.text == "大事な文章")
    }

    /// 送信のあとすぐ次を打ったら、打った文字を消さない。
    @Test func typingRightAfterSendingIsKept() {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        runNext()
        field.text = ""
        clock += 0.03
        composer.dropIfLost(isNotified: true)
        clock += 0.1
        type("あ", composer)
        composer.enter()
        let text = field.text
        field.reportsEmpty = true
        while !waiting.isEmpty { runNext() }
        #expect(!text.isEmpty && field.text == text)
    }

    /// 印を外した直後に文の先頭をたたいても、文字は消えない。
    @Test func tapAtTheStartRightAfterTheReleaseKeepsTheText() {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        runNext()
        field.tap(0)
        composer.dropIfLost(isNotified: true)
        #expect(field.text + field.after == "日本")
    }

    /// 印を外す書き込みや空白を消す書き込みの直後に書くと、iOS が消した文字を戻すことがある。間を空け、打った順に行う。
    @Test(arguments: [0, 1]) func keysRightAfterTheRewriteWaitInOrder(steps: Int) {
        let composer = makeComposer()
        composer.whenQuiet { composer.type("に") }
        #expect(field.marked == "に") // ふだんは待たない
        type("ほ", composer)
        clock += 1
        composer.releaseMark()
        for _ in 0..<steps { runNext() }
        field.log = []
        clock += 0.005
        composer.whenQuiet { composer.type("ん") }
        clock += 0.01
        composer.whenQuiet { composer.enter() }
        #expect(field.log == [] && composer.isComposing)
        clock += 0.03
        waiting.removeLast()()
        #expect(field.text == "日本" && field.marked == "" && !composer.isComposing)
        while !waiting.isEmpty { runNext() }
        #expect(field.text == "日本")
    }

    @Test func keysWellAfterTheRewriteDoNotWait() {
        let composer = makeComposer()
        type("にほ", composer)
        clock += 1
        composer.releaseMark()
        clock += Composer.quietTime + 0.001
        composer.whenQuiet { composer.type("ん") }
        #expect(field.text == "" && field.marked == "二歩ん")
    }

    /// iOS 27 は、未確定をたたくと知らせずに表示を消す。
    @Test func compositionThatVanishedComesBack() {
        field.hidesMarked = true
        field.text = "前"
        let composer = makeComposer()
        type("にほん", composer)
        field.marked = ""
        pause(composer)
        #expect(field.text == "前日本" && composer.isComposing)
    }

    @Test func tapDuringTheRewriteDeletesNothing() {
        field.text = "前の文"
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        field.tap(2)
        runNext()
        #expect(field.text == "前の" && field.after == "文日本 " && !composer.isComposing)
    }

    /// 送信で空になったあとも、次の未確定は置ける。
    @Test func releasesAgainAfterSending() {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        runNext()
        field.text = ""
        clock += 1
        #expect(composer.dropIfLost())
        type("にほん", composer)
        pause(composer)
        #expect(field.marked == "" && field.text == "日本" && composer.isComposing)
    }

    @Test(arguments: [0, 1]) func keysDuringTheRewriteLeaveNothingBehind(steps: Int) {
        for finish in [{ (c: Composer) in c.type("ん") }, { $0.enter() }, { $0.delete() }, { $0.abandon() }] {
            field = FakeField()
            field.text = "前"
            waiting = []
            let composer = makeComposer()
            type("にほ", composer)
            clock += 1
            composer.releaseMark()
            for _ in 0..<steps { runNext() }
            finish(composer)
            let (text, marked) = (field.text, field.marked)
            #expect(!text.contains(" ") && (text + marked).hasPrefix("前") && (text + marked).count > 1)
            while !waiting.isEmpty { runNext() } // 遅れて来た分は何もしない
            #expect(field.text == text && field.marked == marked)
        }
    }

    @Test(arguments: [0, 1]) func sendingDuringTheRewriteLeavesTheFieldEmpty(steps: Int) {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        for _ in 0..<steps { runNext() }
        field.text = ""
        while !waiting.isEmpty { runNext() }
        clock += 1
        composer.dropIfLost() // 書き換えのあとなら、定期の確認で気づく
        #expect(field.text == "" && !composer.isComposing)
        #expect(field.log.last == "unmark")
    }

    @Test(arguments: [false, true]) func tappingTheCompositionCommitsItThere(hidesMarked: Bool) {
        field.hidesMarked = hidesMarked
        field.text = "前"
        let composer = makeComposer()
        type("わたしは", composer)
        composer.releaseMark()
        #expect(field.marked == "私は") // 打った直後は外さない
        pause(composer)
        #expect(field.marked == "" && field.text == "前私は" && composer.isComposing)
        field.tap(2)
        #expect(composer.dropIfLost()) // 待たずに気づく
        #expect(!composer.isComposing)
        #expect(field.text == "前私" && field.after == "は")
        type("にほん", composer)
        composer.enter()
        #expect(field.text == "前私日本" && field.after == "は")
    }

    @Test func keyRightAfterTheTapGoesToTheNewPlace() {
        let composer = makeComposer()
        type("わたしは", composer)
        pause(composer)
        field.tap(1)
        composer.type("に")
        #expect(field.text == "私" && field.marked == "に" && field.after == "は")
    }

    @Test func typingContinuesAfterAPause() {
        field.text = "前"
        let composer = makeComposer()
        type("にほ", composer)
        pause(composer)
        #expect(field.text == "前二歩")
        type("ん", composer)
        #expect(field.text == "前" && field.marked == "日本")
        pause(composer)
        composer.space()
        #expect(field.text == "前" && field.marked == "二本")
        pause(composer)
        composer.delete()
        #expect(field.text == "前" && field.marked == "日本")
        pause(composer)
        composer.enter()
        #expect(field.text == "前日本" && field.marked == "" && !composer.isComposing)
    }

    @Test func everyWayToFinishWorksAfterAPause() {
        let composer = makeComposer()
        type("にほん", composer)
        pause(composer)
        composer.choose(1)
        #expect(field.text == "二本" && !composer.isComposing)
        type("にほん", composer)
        pause(composer)
        composer.insertDirectly("!")
        #expect(field.text == "二本二本!")
        type("に", composer)
        pause(composer)
        composer.delete()
        #expect(field.text == "二本二本!" && field.marked == "" && !composer.isComposing)
        type("がっこう", composer)
        pause(composer)
        composer.moveCursor(by: -1)
        #expect(field.text == "二本二本!" && !field.marked.isEmpty)
        clock += 1
        composer.releaseMark()
        #expect(!field.marked.isEmpty) // 文節を直している間は外さない
    }

    @Test func lateResultAfterTheTapIsIgnored() {
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        pause(composer)
        #expect(field.text == "にほん")
        field.tap(1)
        composer.receive(["日本"], for: requests.last!.id)
        #expect(field.text == "に" && field.after == "ほん" && field.marked == "" && !composer.isComposing)
    }

    @Test func sentAfterAPauseIsForgotten() {
        let composer = makeComposer()
        type("にほん", composer)
        pause(composer)
        field.text = ""
        composer.type("に")
        #expect(field.text == "" && field.marked == "に")
    }

    /// 印を外した直後に送信し、すぐ次を打っても、送った文は戻らない。
    @Test func keyRightAfterSendingAReleasedTextStartsAnew() {
        let composer = makeComposer()
        type("にほん", composer)
        clock += 1
        composer.releaseMark()
        runNext()
        clock += 0.07
        field.text = ""
        clock += 0.14
        composer.type("に")
        #expect(field.text == "" && field.marked == "に")
    }

    /// 打ってすぐ送信し、すぐ次を打っても、送った文は戻らない。
    @Test(arguments: [false, true]) func keyRightAfterSendingAMarkedTextStartsAnew(hidesMarked: Bool) {
        field.hidesMarked = hidesMarked
        let composer = makeComposer()
        composer.type("に")
        field.marked = ""
        clock += 0.05
        composer.type("は")
        #expect(field.marked == "は" && composer.reading == ["は"])
    }

    @Test func conversionArrivingRightAfterSendingDoesNotPutTheTextBack() {
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        field.marked = ""
        field.log = []
        clock += 0.05
        composer.receive(["日本"], for: requests.last!.id)
        #expect(!composer.isComposing)
        #expect(field.marked == "" && field.text == "" && field.log == ["unmark"])
    }

    /// 前の送信の知らせが遅れて届いても、打ち始めた字は消えない。
    @Test func lateNoticeKeepsTheNewComposition() {
        field.hidesMarked = true
        field.reportsEmpty = true
        let composer = makeComposer()
        composer.type("に")
        #expect(!composer.dropIfLost(isNotified: true))
        field.reportsEmpty = false
        composer.type("ほ")
        #expect(composer.reading == Array("にほ"))
    }

    @Test func correctedReadingIsCommittedAsItIs() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.space()
        composer.editReading()
        composer.placeReadingCaret(-3)
        composer.delete()
        #expect(field.marked == "にほん" && field.caret == 0)
        composer.placeReadingCaret(99)
        composer.receive(["古い"], for: requests.last!.id)
        composer.converterReady()
        #expect(composer.readingCaret == 3 && field.marked == "にほん")
        composer.enter()
        #expect(field.text == "にほん" && composer.readingCaret == nil)
    }

    @Test func deletingTheWholeReadingEndsTheComposition() {
        let composer = makeComposer()
        type("にほ", composer)
        composer.editReading()
        composer.delete()
        composer.placeReadingCaret(0)
        composer.delete()
        #expect(field.marked == "に" && composer.isComposing)
        composer.moveCursor(by: 1)
        composer.delete()
        #expect(field.marked.isEmpty && !composer.isComposing && composer.readingCaret == nil)
    }

    @Test func arrowsMoveTheCaretWhenNothingIsComposed() {
        let composer = makeComposer()
        composer.moveCursor(by: -1)
        composer.moveClause(by: 3)
        #expect(field.log == ["move -1", "move 3"])
    }

    @Test func arrowsDoNothingWithoutTheEngine() {
        isReady = false
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        composer.moveCursor(by: -1)
        #expect(field.marked == "にほん")
    }

    /// iOS では、同じ処理の中で setMarked に続けて insert すると、順番が入れ替わって同じ語が 2 回出る。
    @Test func committingWritesTheFieldOnce() {
        let composer = makeComposer()
        type("にほん", composer, answer: false)
        var count = field.log.count
        composer.enter() // 変換を待っている間の確定
        #expect(field.log.count == count + 1)
        #expect(field.text == "日本" && field.marked.isEmpty)

        type("にほん", composer)
        count = field.log.count
        composer.choose(1) // 候補をタップ
        #expect(field.log.count == count + 1)
        #expect(field.marked.isEmpty && !composer.isComposing)

        type("にほん", composer, answer: false)
        count = field.log.count
        composer.insertDirectly("！")
        #expect(field.log.count == count + 1)
        #expect(field.text.hasSuffix("二本！")) // すぐ前に選んだ表記

        for start in [{ composer.space() }, { composer.moveCursor(by: -1) }, { composer.moveClause(by: 1) }] {
            type("にほん", composer, answer: false)
            count = field.log.count
            start()
            #expect(field.log.count == count + 1)
            composer.enter()
            composer.commit()
        }
    }

    /// 打ってすぐ送信され、欄が空になった。次の入力で、送った文字を戻さない。
    @Test func quickSendIsNoticed() {
        let composer = makeComposer()
        type("にほ", composer)
        composer.dropIfLost() // 欄が変わったという知らせ。最後の編集の直後
        type("ん", composer)
        field.marked = ""
        field.caret = 0
        clock = 1
        field.log = []
        composer.type("に")
        #expect(field.log == ["unmark", "mark に"])
        #expect(composer.reading == ["に"])
    }

    @Test func enteringAFieldEndsWhatWasLeft() {
        let composer = makeComposer()
        composer.enterField()
        #expect(field.log == ["unmark"])
        type("にほん", composer)
        composer.enterField()
        #expect(!composer.isComposing && field.text == "日本")
    }

    @Test func dictionariesAddCandidatesAfterTheConversion() {
        lookup = makeLookup()
        let composer = makeComposer()
        type("にほん", composer)
        #expect(Array(composer.candidates.suffix(5)) == ["ニホン", "Japan", "🇯🇵", "🗾", "(^o^)"])
        #expect(composer.meaning == nil) // 選ぶまでは出さない
        composer.choose(composer.candidates.firstIndex(of: "Japan")!)
        #expect(field.text == "Japan")
        type("ごんべんにふるとり", composer)
        #expect(composer.candidates[1] == "誰")
        composer.commit()
        type("かおもじ", composer)
        #expect(composer.candidates == ["<かおもじ>", "(^o^)", ";-)", "かおもじ", "カオモジ"])
    }

    @Test func loadingAllKeepsTheSelection() {
        lookup = makeLookup()
        let composer = makeComposer()
        type("にほん", composer)
        let before = composer.candidates
        while composer.selected != before.firstIndex(of: "ニホン") { composer.space() }
        composer.loadAll()
        #expect(composer.candidates.count > before.count)
        #expect(Set(composer.candidates).count == composer.candidates.count)
        #expect(composer.candidates[composer.selected!] == "ニホン")
        let count = composer.candidates.count
        composer.loadAll()
        #expect(composer.candidates.count == count)
        composer.enter()
        #expect(field.text == "ニホン")
    }

    /// 英字キーで打つ。エンジンは何も返さない。
    private func typeLetters(_ text: String, _ composer: Composer) throws {
        for c in text {
            composer.typeText(String(c))
            if field.marked.isEmpty { continue }
            composer.receive([], for: try #require(requests.last).id)
        }
    }

    @Test func mailDomainIsLearnedAndOfferedAfterAnotherName() throws {
        let composer = makeComposer()
        try typeLetters("taro@Example.com", composer)
        composer.enter()
        #expect(field.text == "taro@Example.com")
        composer.insertDirectly("\n")

        try typeLetters("hanako@", composer)
        #expect(composer.choices == ["hanako@", "hanako@example.com"])
        try typeLetters("ex", composer)
        composer.choose(try #require(composer.choices.firstIndex(of: "hanako@example.com")))
        #expect(field.text == "taro@Example.com\nhanako@example.com" && field.marked.isEmpty)
        composer.insertDirectly("\n")

        // 名前を先に確定していても、ドメインを出す
        try typeLetters("jiro", composer)
        composer.enter()
        try typeLetters("@", composer)
        #expect(composer.choices == ["@", "@example.com"])

        // 長押しで消せる
        let index = try #require(composer.choices.firstIndex(of: "@example.com"))
        composer.forget(try #require(composer.learned(at: index)))
        #expect(composer.choices == ["@"])
    }

    @Test func accountNameIsNeitherLearnedNorOfferedDomains() throws {
        memory.useDomains(in: "taro@example.com", as: "taro@example.com", context: "")
        let composer = makeComposer()
        try typeLetters("@", composer)
        #expect(field.text == "@" && field.marked.isEmpty)
        try typeLetters("taro", composer)
        composer.enter()
        #expect(field.text == "@taro")
        #expect(memory.entries.filter { $0.text.contains("@") }.map(\.text) == ["@example.com"])
    }

    @Test func typedEnglishWordIsLearnedAndPredictedNextTime() throws {
        lookup = makeLookup()
        let composer = makeComposer()
        for c in "nanoflick" { composer.typeText(String(c)) }
        composer.receive([], for: try #require(requests.last).id)
        composer.enter()
        #expect(field.text == "nanoflick")

        composer.typeText("n")
        composer.typeText("a")
        composer.receive([], for: try #require(requests.last).id)
        #expect(composer.choices.contains("nanoflick"))
        composer.enter()

        // 英単語補完から選んだ語も学習して次回予測に出る
        composer.typeText("h")
        composer.typeText("e")
        composer.receive([], for: try #require(requests.last).id)
        let helloIndex = try #require(composer.choices.firstIndex(of: "hello"))
        composer.choose(helloIndex)

        composer.typeText("h")
        composer.receive([], for: try #require(requests.last).id)
        #expect(composer.choices.contains("hello"))
    }

    @Test func englishWordsAreCompletedInPlace() {
        lookup = makeLookup()
        let composer = makeComposer()
        composer.insertDirectly("H")
        #expect(composer.choices.isEmpty)
        composer.insertDirectly("e")
        #expect(composer.choices.first == "Help")
        composer.insertDirectly("x")
        #expect(composer.choices.isEmpty)
        composer.delete()
        #expect(composer.choices == ["Help", "Hello", "Helpful", "Hell"])
        composer.choose(1)
        #expect(field.text == "Hello" && composer.choices.isEmpty)
        composer.insertDirectly(" ")
        composer.insertDirectly("w")
        composer.insertDirectly("o")
        #expect(composer.choices == ["world"])
        composer.moveCursor(by: -1)
        #expect(composer.choices.isEmpty)
    }

    @Test func clearedFieldForgetsTheComposition() {
        let composer = makeComposer()
        type("にほん", composer)
        clock = 1
        #expect(!composer.dropIfLost())
        field.marked = "" // アプリが送信して欄を空にした
        #expect(composer.dropIfLost())
        type("に", composer)
        #expect(field.text + field.marked == "<に>")
        #expect(requests.last?.context == "")
    }

    @Test func fieldThatHidesMarkedTextIsNotMistakenForCleared() {
        let composer = makeComposer()
        field.hidesMarked = true
        type("にほん", composer)
        clock = 1
        #expect(!composer.dropIfLost())
        #expect(composer.isComposing)
    }

    /// iOS 27 の標準の入力欄は、未確定を文脈に含めない。送信で空になったことは、文字の有無で分かる。
    @Test func clearedFieldIsNoticedEvenWhenItHidesMarkedText() {
        field.hidesMarked = true
        for (written, wait) in [("", true), ("前の文", true), ("", false)] {
            let composer = makeComposer()
            field.text = written
            type("にほん", composer)
            clock += 1
            if wait { #expect(!composer.dropIfLost()) }
            (field.text, field.marked, field.log) = ("", "", [])
            composer.type("に")
            #expect(field.log == ["unmark", "mark に"])
            #expect(composer.reading == ["に"])
            composer.commit()
        }
    }

    /// 前の文の終わりと未確定の始まりが同じ字でも、見えていると取り違えない。
    @Test func sameLetterBeforeHiddenMarkedTextIsNotMistakenForIt() {
        let composer = makeComposer()
        field.hidesMarked = true
        field.text = "ほに"
        type("に", composer, answer: false)
        clock += 1
        #expect(!composer.dropIfLost())
        type("ほん", composer)
        clock += 1
        #expect(!composer.dropIfLost())
        #expect(composer.isComposing && field.marked == "日本")
    }

    @Test func leavingKeepsTheVisibleText() {
        let composer = makeComposer()
        type("にほん", composer)
        composer.abandon()
        #expect(field.text == "日本")
        #expect(!composer.isComposing)
    }

    @Test func contextIsTheLastPartOfTheCurrentLine() {
        let composer = makeComposer()
        field.text = "前の行\n" + String(repeating: "あ", count: 50) + "です"
        composer.type("に")
        #expect(requests.last?.context == String(repeating: "あ", count: 38) + "です")
    }

    // MARK: - 変換しない欄

    @Test func kanaIsEnteredAsTypedInReadingFields() {
        let composer = makeComposer()
        composer.convertsKana = false
        type("か", composer)
        composer.modifyLast()
        type("っこう", composer)
        #expect(field.text == "がっこう" && field.marked.isEmpty && !composer.isComposing)
        #expect(requests.isEmpty && composer.choices.isEmpty && memory.isEmpty)
        composer.delete()
        #expect(field.text == "がっこ")
        composer.convertsKana = true
        type("にほん", composer)
        #expect(field.marked == "日本")
    }

    /// 入力欄の文脈は遅れて届くので、打った直後の濁点は自分の控えに付ける。
    @Test func markGoesToTheLastKanaEvenIfTheFieldIsLate() {
        let composer = makeComposer()
        composer.convertsKana = false
        type("たか", composer)
        field.reportsEmpty = true
        composer.modifyLast(.dakuten)
        #expect(field.text == "たが")
        composer.delete()
        composer.modifyLast(.dakuten)
        #expect(field.text == "だ")
    }

    // MARK: - ユーザー辞書

    private func register(_ words: [(String, String)], _ composer: Composer) {
        for (reading, text) in words { composer.dictionary.add(.init(reading: reading, text: text)!) }
    }

    @Test func registeredWordIsSecondUntilChosen() {
        let composer = makeComposer()
        register([("にほん", "二本松"), ("にほん", "にほん")], composer)
        type("にほん", composer)
        #expect(field.marked == "日本")
        #expect(composer.candidates == ["日本", "にほん", "二本松", "二本", "ニホン"])
        composer.choose(2)
        #expect(field.text == "二本松")
        type("にほん", composer)
        #expect(Array(composer.candidates.prefix(3)) == ["二本松", "にほん", "日本"])
        #expect(field.marked == "二本松")
    }

    @Test func spaceVisitsRegisteredWordsAndSkipsPredictions() {
        let composer = makeComposer()
        memory.learn("にほんご", as: "日本語", insteadOf: "二本後")
        register([("にほん", "二本松"), ("にほんばし", "日本橋")], composer)
        type("にほん", composer)
        #expect(composer.candidates == ["日本", "二本松", "日本橋", "日本語", "二本", "にほん", "ニホン"])
        composer.space()
        #expect(field.marked == "二本松")
        composer.space()
        #expect(field.marked == "二本")
        composer.commit()
        type("にほん", composer)
        composer.choose(composer.candidates.firstIndex(of: "日本橋")!)
        #expect(field.text == "二本日本橋")
        #expect(memory.entries.last { $0.text == "日本橋" }?.reading == "にほんばし")
    }

    @Test func registeredWordWorksBeforeTheConverterIsReady() {
        isReady = false
        let composer = makeComposer()
        register([("めあど", "a@example.com")], composer)
        type("めあど", composer, answer: false)
        composer.settle()
        #expect(composer.candidates == ["めあど", "a@example.com", "メアド"])
        composer.choose(1)
        #expect(field.text == "a@example.com")
    }

    @Test func registeredWordIsOfferedForItsClause() {
        let composer = makeComposer()
        register([("がっ", "合")], composer)
        type("がっこう", composer)
        composer.moveClause(by: -1)
        while composer.clause != 0 { composer.moveClause(by: -1) }
        #expect(Array(composer.choices.prefix(3)) == ["<がっ>", "合", "別"])
    }

    // MARK: - 続きの予測

    private func say(_ reading: String, _ composer: Composer) {
        type(reading, composer)
        composer.enter()
    }

    /// 新しい欄で打ち始める。
    private func start(_ composer: Composer) {
        field.text = ""
        clock += 1
        composer.enterField()
    }

    /// 「日本」の続きに「学校」を覚えた状態。
    private func makeLinked() -> Composer {
        links = PhraseLinks()
        let composer = makeComposer()
        say("にほん", composer)
        say("がっこう", composer)
        start(composer)
        #expect(composer.choices.isEmpty)
        return composer
    }

    @Test func whatFollowedIsOfferedAndTapped() {
        let composer = makeLinked()
        say("がっこう", composer)
        say("わたし", composer)
        start(composer)
        say("にほん", composer)
        #expect(composer.choices == ["学校"] && composer.chosen == nil)
        type("わ", composer)
        #expect(!composer.choices.contains("学校")) // 打っている間は変換の候補
        composer.delete()
        #expect(composer.choices == ["学校"])
        let before = field.log.count
        composer.choose(0)
        #expect(field.text == "日本学校" && field.log[before...] == ["insert 学校"])
        #expect(composer.choices == ["私"]) // 続きの続き
        composer.choose(0)
        composer.choose(0)
        #expect(field.text == "日本学校私" && composer.choices.isEmpty)
    }

    @Test func spaceAndEnterDoNotTakeTheOffer() {
        let composer = makeLinked()
        say("にほん", composer)
        composer.space()
        composer.enter()
        #expect(field.text == "日本 \n")
    }

    @Test(arguments: [false, true]) func marksAndNewLinesKeepTheChain(hidesOtherLines: Bool) {
        field.hidesOtherLines = hidesOtherLines
        let composer = makeLinked()
        say("にほん", composer)
        composer.type("。")
        composer.enter()
        composer.enter()
        #expect(composer.choices == ["学校"])
        clock += 1
        composer.dropIfLost(isNotified: true)
        #expect(composer.choices == ["学校"])
        say("わたし", composer)
        #expect(links!.links.contains { $0.before == "日本" && $0.text == "私" })
        clock += 1
        composer.dropIfLost()
        #expect(field.text == "日本。\n\n私")
        type("が", composer)
        composer.enter()
        #expect(links!.links.contains { $0.before == "私" })
    }

    @Test func otherKeysBreakTheChain() {
        let composer = makeLinked()
        for key in ["a", "1", "😀"] {
            say("にほん", composer)
            #expect(composer.choices == ["学校"])
            composer.insertDirectly(key)
            #expect(composer.choices.isEmpty)
            composer.insertDirectly(" ")
            #expect(composer.choices.isEmpty)
        }
        say("にほん", composer)
        composer.moveCursor(by: -1)
        #expect(composer.choices.isEmpty)
        say("にほん", composer)
        composer.modifyLast() // かなではないので変わらない
        #expect(composer.choices == ["学校"])
        say("にほん", composer)
        type("か", composer)
        composer.insertDirectly("a") // 確定と同時に入れた文字
        #expect(composer.choices.isEmpty)
        #expect(links!.links.count(where: { $0.text == "<か>" }) == 2)
    }

    @Test func sendingBreaksTheChainAtOnce() {
        let composer = makeLinked()
        var updates = 0
        composer.onUpdate = { updates += 1 }
        say("にほん", composer)
        updates = 0
        field.text = ""
        composer.dropIfLost()
        #expect(composer.choices == ["学校"]) // 知らせがなければ、古い文脈かもしれない
        composer.dropIfLost(isNotified: true)
        #expect(composer.choices.isEmpty && updates == 1)
        let before = links!.links
        say("わたし", composer)
        #expect(links!.links == before)
        // 知らせが来なくても、しばらくすれば気づく
        field.text = ""
        say("にほん", composer)
        field.text = ""
        clock += 1
        composer.dropIfLost()
        #expect(composer.choices.isEmpty)
    }

    @Test(arguments: [false, true]) func textSentWithoutEnterIsLinkedToWhatCameBefore(isReleased: Bool) {
        links = PhraseLinks()
        let composer = makeComposer()
        say("にほん", composer)
        type("がっこう", composer)
        if isReleased {
            clock += 1
            composer.releaseMark()
            runNext()
        }
        clock += 1
        composer.dropIfLost()
        (field.text, field.marked) = ("", "")
        composer.dropIfLost(isNotified: true)
        #expect(!composer.isComposing && composer.choices.isEmpty)
        #expect(links!.links.map(\.before) == ["日本", "日本"] && links!.links.map(\.text) == ["学校", "学校"]) // 文と文節
        let before = links!.links
        say("わたし", composer)
        #expect(links!.links == before)
    }

    @Test func movingTheCaretBreaksTheChain() {
        let composer = makeLinked()
        field.text = "前の文"
        clock += 1
        say("にほん", composer)
        clock += 1
        composer.dropIfLost()
        #expect(composer.choices == ["学校"])
        field.tap(2)
        composer.dropIfLost(isNotified: true)
        #expect(composer.choices.isEmpty)
        // 確かめる前に動いていても気づく
        field.tap(5)
        say("にほん", composer)
        field.tap(1)
        clock += 1
        composer.choose(0)
        #expect(field.text == "前" && composer.choices.isEmpty)
    }

    @Test func turnedOffNothingIsOfferedOrLearned() {
        let composer = makeLinked()
        say("にほん", composer)
        #expect(composer.isPredictingNext)
        composer.predictsNext = false
        #expect(composer.choices.isEmpty && !composer.isPredictingNext)
        let before = links!.links
        say("にほん", composer)
        say("わたし", composer)
        type("にほんご", composer)
        composer.moveCursor(by: 1)
        composer.enter() // 文節までの確定
        composer.commit()
        #expect(links!.links == before && composer.choices.isEmpty)
        #expect(memory.text(for: "にほん") == nil && !memory.isEmpty) // ほかの学習は続ける
        start(composer)
        composer.predictsNext = true
        say("にほん", composer)
        #expect(composer.choices == ["学校"])
        type("わ", composer)
        #expect(!composer.isPredictingNext)
    }

    @Test func anotherFieldStartsANewChain() {
        let composer = makeLinked()
        say("にほん", composer)
        let before = links!.links
        composer.enterField() // すぐに移っても切る
        #expect(composer.choices.isEmpty)
        say("わたし", composer)
        #expect(links!.links == before)
        say("にほん", composer)
        composer.abandon() // キーボードを閉じた
        #expect(composer.choices.isEmpty)
    }

    @Test func fieldThatShowsNothingKeepsTheChain() {
        let composer = makeLinked()
        field.hidesOtherLines = true
        say("にほん", composer)
        field.text = "日本\n" // 文脈は空になる
        clock += 1
        composer.dropIfLost()
        #expect(composer.choices == ["学校"])
    }

    @Test func deletedTextIsForgottenAndTheRightOneIsLearned() {
        let composer = makeLinked()
        let before = links!.links
        say("にほん", composer)
        say("わたしは", composer)
        #expect(links!.links != before && composer.choices.isEmpty)
        composer.delete()
        #expect(field.text == "日本私" && links!.links == before && composer.choices.isEmpty)
        composer.delete()
        #expect(field.text == "日本" && composer.choices == ["学校"]) // すべて消えたら、前の続きに戻る
        say("わたし", composer)
        #expect(links!.links.contains { $0.before == "日本" && $0.text == "私" })
        #expect(!links!.links.contains { $0.text == "私は" })
    }

    @Test func textAfterALeftoverIsNotLinked() {
        let composer = makeLinked()
        let before = links!.links
        say("にほん", composer)
        say("わたしは", composer)
        composer.delete()
        say("がっこう", composer)
        #expect(field.text == "日本私学校" && links!.links == before)
        say("にほん", composer) // ここからは新しいつながり
        #expect(links!.links.contains { $0.before == "学校" && $0.text == "日本" })
    }

    @Test func deletingAMarkKeepsTheOffer() {
        let composer = makeLinked()
        say("にほん", composer)
        composer.type("。")
        composer.delete()
        #expect(field.text == "日本" && composer.choices == ["学校"])
        composer.delete()
        composer.delete()
        #expect(field.text.isEmpty && composer.choices.isEmpty)
        composer.delete()
        #expect(composer.choices.isEmpty)
    }

    @Test func phrasesAppearWhenTheyArrive() {
        links = PhraseLinks()
        let composer = makeComposer()
        func say(_ reading: String, as text: String) {
            editor.split[reading] = [Clause(length: 1, text: String(text.prefix(1))), Clause(length: 1, text: "の"), Clause(length: 2, text: "猫")]
            for c in reading { composer.type(c) }
            composer.receive([text], for: requests.last!.id)
            composer.enter()
        }
        say("きのねこ", as: "木の猫")
        self.say("にほん", composer)
        start(composer)
        editor.isSlow = true
        var updates = 0
        composer.onUpdate = { updates += 1 }
        say("いのねこ", as: "井の猫")
        #expect(composer.choices.isEmpty)
        updates = 0
        editor.arrive()
        #expect(composer.choices == ["日本"] && updates == 1) // 文は違っても、最後の文節の続きが出る
        // 打ち始めたあとに届いても、画面は変えない
        start(composer)
        say("いのねこ", as: "井の猫")
        type("わ", composer)
        updates = 0
        editor.arrive()
        #expect(updates == 0)
        composer.delete()
        #expect(composer.choices == ["日本"])
    }

    @Test func partOfAClauseCommitIsLinked() {
        links = PhraseLinks()
        let composer = makeComposer()
        type("にほんご", composer)
        composer.moveCursor(by: 1) // <にほん><ご>
        composer.enter()
        #expect(field.text == "<にほん>" && composer.isComposing)
        composer.enter()
        #expect(links!.links.map(\.before) == ["<にほん>", "<にほん>"])
        #expect(links!.links.map(\.reading) == ["ご", "ご"])
    }

    @Test func chosenPredictionIsLinkedWithItsWholeReading() {
        links = PhraseLinks()
        let composer = makeComposer()
        say("がっこう", composer)
        start(composer)
        say("にほん", composer)
        type("がっ", composer)
        composer.choose(composer.candidates.firstIndex(of: "学校")!)
        #expect(field.text == "日本学校")
        #expect(links!.links.map(\.reading) == ["がっこう", "がっこう"] && links!.links.map(\.text) == ["学校", "学校"])
    }

    @Test func longTextIsOnlyLinkedByItsPhrases() {
        links = PhraseLinks()
        let long = String(repeating: "な", count: 26)
        let clauses = [Clause(length: 13, text: "<長い"), Clause(length: 1, text: "の"), Clause(length: 12, text: "話>")]
        editor.split[long] = clauses
        let composer = makeComposer()
        for c in long { composer.type(c) }
        composer.receive(["<長いの話>"], for: requests.last!.id)
        composer.commit()
        #expect(links!.links.map(\.before) == ["<長いの"] && links!.links.map(\.text) == ["話>"])
        #expect(memory.isEmpty)
    }
}

struct LayoutTests {
    @Test func keysFillTheBoardWithoutOverlap() {
        for id in LayoutId.allCases where !id.isQwerty {
            for globe in [false, true] {
                // 0.5 列ごとのマスに分けて数える
                var cells = Set<Int>()
                for key in Layouts.keys(id, needsGlobe: globe, isComposing: false, enterLabel: "改行") {
                    for y in 0..<Int((key.rect.height * 4).rounded()) {
                        for x in 0..<Int((key.rect.width * 10).rounded()) {
                            let cell = (Int((key.rect.y * 4).rounded()) + y) * 10 + Int((key.rect.x * 10).rounded()) + x
                            #expect(cells.insert(cell).inserted, "\(id) \(key.slot)")
                        }
                    }
                }
                #expect(cells.count == 40)
            }
        }
    }

    @Test func oneKeySwitchesLayouts() throws {
        func key(_ slot: String, _ id: LayoutId, isComposing: Bool = false) throws -> FlickKey {
            try #require(Layouts.keys(id, needsGlobe: true, isComposing: isComposing, enterLabel: "改行").first { $0.slot == slot })
        }
        let kana = try key("side0", .kana), number = try key("side0", .number), abc = try key("side0", .abc)
        #expect([kana, number, abc].map(\.action) == [.switchLayout(.number), .switchLayout(.abc), .switchLayout(.kana)])
        #expect([kana, number, abc].map(\.label) == ["数英", "ABC", "あいう"])
        #expect(kana.flicks == [.left: .switchLayout(.number), .right: .switchLayout(.abc)])
        #expect(number.flicks == [.up: .switchLayout(.kana), .right: .switchLayout(.abc)])
        #expect(kana.preview(for: .right) == "ABC" && kana.preview(for: .up).isEmpty)
        for isComposing in [false, true] {
            let reading = try key("side1", .kana, isComposing: isComposing)
            #expect(reading.action == .editReading && reading.isEnabled == isComposing)
            #expect(try key("kaomoji", .kana, isComposing: isComposing).action == .symbols(.kaomoji))
        }
    }

    @Test func letterCase() {
        var c = LetterCase()
        #expect(c.apply(to: "a") == "a")
        c.press(at: 1)
        #expect(c.apply(to: "a") == "A")
        #expect(c.apply(to: "a") == "a")
        c.press(at: 2)
        c.press(at: 3) // ゆっくり 2 回なら戻る
        #expect(!c.isUpper)
        c.press(at: 10)
        c.press(at: 10.2)
        #expect(c.isLocked)
        #expect(c.apply(to: "a") + c.apply(to: "b") == "AB")
        c.press(at: 10.3)
        #expect(c.apply(to: "a") == "a")
    }

    @Test func everyKanaCanBeTyped() {
        var typed = Set<Character>()
        for key in Layouts.keys(.kana, needsGlobe: false, isComposing: false, enterLabel: "改行") {
            for case .kana(var c) in FlickDirection.allCases.compactMap({ key.action(for: $0) }) {
                while typed.insert(c).inserted, let next = Kana.next(after: c) { c = next }
            }
        }
        for c in "あいうえおかがきぎくぐけげこごさざしじすずせぜそぞただちぢつづてでとどなにぬねのはばぱひびぴふぶぷへべぺほぼぽまみむめもやゆよらりるれろわをんぁぃぅぇぉっゃゅょゔー、。" {
            #expect(typed.contains(c), "\(c)")
        }
    }

    @Test func flickDirections() {
        #expect(FlickDirection(dx: 5, dy: -5) == .center)
        #expect(FlickDirection(dx: -30, dy: 10) == .left)
        #expect(FlickDirection(dx: 10, dy: -30) == .up)
        #expect(FlickDirection(dx: 30, dy: 10) == .right)
        #expect(FlickDirection(dx: 0, dy: 30) == .down)
    }

    @Test func katakana() { #expect(Kana.katakana("らーめん、ゔ") == "ラーメン、ヴ") }
}
