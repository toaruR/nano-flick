// SPDX-License-Identifier: MIT
// 盤面のキーを順に押したのと同じ操作を、本物のモデルで動かす。
// 使い方: try-nano <モデルのフォルダー> [cases.tsv (読み<TAB>正解)]

import Foundation
import NanoEngine
import NanoFlickCore

@MainActor
final class Field: TextTarget {
    var text = "", marked = ""
    var textBefore: String { text + marked }
    func setMarked(_ text: String, caret: Int) { marked = text }
    func moveCaret(by offset: Int) {}
    func insert(_ text: String) { self.text += text; marked = "" }
    func deleteBackward() { _ = text.popLast() }
    func unmark() { text += marked; marked = "" }
}

func check(_ ok: Bool, _ message: String) {
    print(ok ? "OK  " : "NG  ", message)
    if !ok { exit(1) }
}

@MainActor
func run() throws {
    let engine = NanoEngine()
    let opened = DispatchSemaphore(value: 0)
    engine.open(model: CommandLine.arguments[1]) { ok in
        check(ok, "モデルを開いた")
        opened.signal()
    }
    opened.wait()

    let field = Field()
    let composer = Composer(target: field, converter: .init(
        start: { _ in },
        wait: { engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ), editor: engine)

    /// 打つたびに変換する。濁点などは「小゛゜」キーで打つ。
    func type(_ reading: String) {
        for c in reading {
            var base = c, presses = 0
            if let first = Kana.base(of: c) { (base, presses) = first }
            composer.type(base)
            composer.settle()
            for _ in 0..<presses { composer.modifyLast() }
        }
    }

    type("きょうはいいてんきですね。")
    check(field.marked == "今日はいい天気ですね。", field.marked)
    composer.enter()
    type("がっこうへいく")
    check(field.marked == "学校へ行く", field.marked)
    print("     候補:", composer.candidates.joined(separator: " / "))
    composer.space()
    composer.enter()
    check(!composer.isComposing, "確定: " + field.text)

    // 文節
    field.text = ""
    composer.forgetContext()
    type("ここではきものをぬいでください")
    composer.moveCursor(by: 1)
    check(composer.clauses.first?.length == 3, "広げる: " + composer.clauses.map(\.text).joined(separator: "|"))
    print("     候補:", composer.choices.prefix(8).joined(separator: " / "))
    composer.enter()
    check(composer.isComposing && !field.text.isEmpty, "文節まで確定: \(field.text) + 未確定 \(field.marked)")
    composer.enter()
    type("らいぶへんかん")
    composer.moveCursor(by: -1)
    check(composer.clauses.map(\.length) == [6, 1], "縮める: " + composer.clauses.map(\.text).joined(separator: "|"))
    composer.delete()
    check(composer.clause == nil, "戻す: " + field.marked)
    composer.moveClause(by: 1)
    composer.moveClause(by: 1)
    composer.choose(1)
    composer.enter()
    check(!composer.isComposing, "選んで確定: " + field.text)

    // 落ちないこと
    for reading in ["ー", "ん", "っっっっっっ", "「」、。？！…〜", "ゔぁゔぃ", String(repeating: "あ", count: 80),
                    String(repeating: "きょうはいいてんきですね。", count: 20)] {
        let start = Date()
        type(reading)
        let shown = field.marked.isEmpty ? field.text : field.marked
        print("OK  ", "\(reading.count) 字", String(format: "%.1fs", -start.timeIntervalSinceNow), String(shown.suffix(24)))
        composer.enter()
    }

    if CommandLine.arguments.count > 2 {
        let cases = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8).split(separator: "\n")
            .map { $0.split(separator: "\t").map(String.init) }.filter { $0.count == 2 }
        var right = 0, times: [Double] = []
        for pair in cases {
            field.text = ""
            composer.forgetContext()
            for c in pair[0] {
                composer.type(c)
                composer.settle()
                times.append(engine.milliseconds)
            }
            composer.enter()
            if field.text == pair[1] { right += 1 }
        }
        times.sort()
        print("正解 \(right)/\(cases.count)", String(format: "中央値 %.1fms 最大 %.1fms", times[times.count / 2], times.last!))
    }
}

try MainActor.assumeIsolated { try run() }
