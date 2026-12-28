// SPDX-License-Identifier: MIT

import Testing
@testable import NanoFlickCore

/// 入力欄のまねごと。確定した文字と未確定の文字を分けて持つ。
@MainActor
final class FakeField: TextTarget {
    var text = "", marked = "", log: [String] = []
    var textBefore: String { text + marked }
    func setMarked(_ text: String) { marked = text; log.append("mark \(text)") }
    func insert(_ text: String) { self.text += text; marked = ""; log.append("insert \(text)") }
    func deleteBackward() { if marked.isEmpty { _ = text.popLast() } else { marked.removeLast() }; log.append("delete") }
    func unmark() { text += marked; marked = ""; log.append("unmark") }
}

@MainActor
final class ComposerTests {
    private var field = FakeField()
    private var requests: [ConversionRequest] = []
    private var clock = 0.0
    private var isReady = true

    private func convert(_ reading: String) -> [String] {
        ["にほん": ["日本", "二本", "にほん"], "にほ": ["二歩"], "がっこう": ["学校"]][reading] ?? ["<\(reading)>"]
    }

    private func makeComposer() -> Composer {
        Composer(target: field,
                 converter: .init(start: { [unowned self] in requests.append($0) },
                                  wait: { [unowned self] in isReady ? convert($0.reading) : nil }),
                 now: { [unowned self] in clock })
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

    @Test func deleteToEmptyLeavesNothing() {
        let composer = makeComposer()
        type("にほ", composer)
        composer.delete()
        #expect(field.marked == "<に>")
        composer.delete()
        #expect(field.text + field.marked == "")
        #expect(!composer.isComposing)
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
        type("にほん", composer)
        field.marked = ""
        clock = 1
        #expect(!composer.dropIfLost())
        #expect(composer.isComposing)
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
}

struct LayoutTests {
    @Test func keysFillTheBoardWithoutOverlap() {
        for id in LayoutId.allCases {
            for globe in [false, true] {
                var cells = Set<Int>()
                for key in Layouts.keys(id, needsGlobe: globe, isComposing: false, enterLabel: "改行") {
                    for row in key.row..<key.row + key.rows {
                        #expect(cells.insert(row * 10 + key.column).inserted, "\(id) \(key.slot)")
                    }
                }
                #expect(cells.count == Layouts.columns * Layouts.rows)
            }
        }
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
