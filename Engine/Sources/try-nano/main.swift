// SPDX-License-Identifier: MIT
// 盤面のキーを順に押したのと同じ操作を、本物のモデルで動かす。
// 使い方: try-nano <モデルのフォルダー> [cases.tsv (読み<TAB>正解)]
// 環境変数 NANO_DICTIONARIES に build/Dictionaries と同じ形のフォルダーを渡すと、辞書も使う。

import Foundation
import NanoEngine
import NanoFlickCore

@MainActor
final class Field: TextTarget {
    var text = "", marked = ""
    var textBefore: String { text + marked }
    var textAfter: String { "" }
    var hasText: Bool { !textBefore.isEmpty }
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
    let dictionaries = ProcessInfo.processInfo.environment["NANO_DICTIONARIES"]
    engine.open(model: CommandLine.arguments[1], dictionaries: dictionaries) { ok in
        check(ok, "モデルを開いた")
        opened.signal()
    }
    opened.wait()

    let field = Field()
    let composer = Composer(target: field, converter: .init(
        start: { _ in },
        wait: { engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ), editor: engine, lookup: dictionaries.map { LookupDictionary(directory: URL(fileURLWithPath: $0)) })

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

    // 数字を打って ⌫ で短くする (前の計算の先頭と同じ形になり、落ちたことがある)
    field.text = ""
    composer.enterField()
    for c in "123" {
        composer.type(c)
        composer.settle()
    }
    composer.delete()
    check(composer.isComposing && composer.candidates.contains("12"), "数字の⌫: " + composer.candidates.prefix(3).joined(separator: " / "))
    composer.commit()

    // 文節
    field.text = ""
    composer.enterField()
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

    // 前に選んだ表記
    let remembering = Composer(target: field, converter: .init(
        start: { _ in },
        wait: { engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ), editor: engine, memory: ConversionMemory())
    func shown(_ reading: String) -> String {
        field.text = ""
        remembering.enterField()
        for c in reading { remembering.type(c) }
        remembering.settle()
        return field.marked
    }
    for (reading, sentence) in [("わたし", "わたしはがくせいです"), ("はし", "はしをわたる")] {
        print("     はじめ:", shown(sentence))
        _ = shown(reading)
        let kana = remembering.candidates.firstIndex(of: reading)!
        remembering.choose(kana)
        check(shown(reading) == reading, "かなを覚えた: " + remembering.candidates.prefix(4).joined(separator: " / "))
        print("     文の中:", shown(sentence))
        remembering.moveClause(by: 1)
        print("     文節:", remembering.clauses.map(\.text).joined(separator: "|"), remembering.choices.prefix(4).joined(separator: " / "))
        remembering.enter()
    }

    // 予測。文節に分けて覚えるのは裏で進むので、届くまで待つ
    let predicting = Composer(target: field, converter: .init(
        start: { _ in },
        wait: { engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ), editor: engine, memory: ConversionMemory())
    func offered(_ reading: String) -> [String] {
        field.text = ""
        predicting.enterField()
        for c in reading { predicting.type(c) }
        predicting.settle()
        return predicting.candidates
    }
    for reading in ["がくしゅうもじれつ", "きょうはかいぎがあります", "おつかれさまです", "とうきょうとっきょきょかきょく",
                    "ちゃぷ", "だっこ", "ちゃぷがだっこする"] {
        _ = offered(reading)
        let start = DispatchTime.now()
        predicting.moveClause(by: 1)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
        print("     文節:", predicting.clauses.map { $0.text }.joined(separator: "|"), String(format: "%.1fms", ms))
        predicting.delete()
        predicting.commit()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }
    for typed in ["が", "がくし", "これはがくし", "か", "きょ", "きょう", "お", "おつか", "と", "とうき", "ち", "ちや", "た", "たつこ"] {
        print("     予測:", typed, "→", offered(typed).prefix(6).joined(separator: " / "))
    }
    predicting.commit()

    // 続きの予測。確定した文を文節に分け、つながりを覚える
    let links = PhraseLinks(), splitting = ConversionMemory()
    var savedBytes = 0
    links.onChange = { savedBytes = $0.count }
    var asked: ConversionRequest?
    let writing = Composer(target: field, converter: .init(
        start: { _ in },
        wait: {
            asked = $0
            return engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading)
        }
    ))
    func commit(_ reading: String) {
        field.text = ""
        writing.enterField()
        for c in reading { writing.type(c) }
        writing.settle()
        let text = field.marked
        writing.commit()
        let id = links.commit(reading, as: text), start = DispatchTime.now()
        var isDone = false
        engine.splitClauses(asked!, shown: text) { clauses in
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
            let phrases = splitting.phrases(reading, as: text, clauses: clauses)
            links.resolve(id, phrases: phrases)
            print("     つながり:", phrases.map(\.text).joined(separator: "|"), "(\(reading.count) 字)", String(format: "%.1fms", ms))
            isDone = true
        }
        while !isDone { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    let mail = ["まいどおせわになっております。", "やまだしょうじのさとうです。", "つきましては、らいしゅうのかいぎのけんでごれんらくいたしました。",
                "おせわになっております。つきましてはごかくにんをおねがいいたします。",
                "いつもおせわになっております。やまだしょうじのさとうです。らいしゅうのかいぎのしりょうをおおくりしますので、ごかくにんをおねがいいたします。"]
    for reading in mail { commit(reading) }
    links.breakChain()
    commit(mail[0])
    let offeredNext = links.continuations.map(\.text)
    check(offeredNext.first == engine.convertNow(id: 0, context: "", reading: "やまだしょうじのさとうです")?.first,
          "続き: " + offeredNext.joined(separator: " / ") + " (保存 \(savedBytes) バイト)")
    links.breakChain()

    // 同じことを、打つところから通しで行う。続きは押すだけで入れる
    let chaining = Composer(target: field, converter: .init(
        start: { _ in },
        wait: { engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ), editor: engine, memory: ConversionMemory(), links: PhraseLinks())
    func write(_ reading: String) {
        for c in reading { chaining.type(c) }
        chaining.enter()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }
    let letter = ["まいどおせわになっております。", "やまだしょうじのさとうです。", "つきましてはごかくにんをおねがいいたします。"]
    field.text = ""
    chaining.enterField()
    for reading in letter { write(reading) }
    let written = field.text
    field.text = ""
    chaining.enterField()
    write(letter[0])
    while let first = chaining.choices.first, field.text.count < 60 {
        print("     通し:", chaining.choices.joined(separator: " / "))
        chaining.choose(0)
        chaining.type("。")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(field.text.hasSuffix(first + "。"), "押した続き: " + field.text)
    }
    check(field.text == written, "通しで同じ文になる: " + written)

    // 辞書
    if dictionaries != nil {
        for (reading, wanted) in [("りんご", "apple"), ("にほん", "🇯🇵"), ("えがお", "😻"), ("にこにこ", "😊"), ("ごんべんにふるとり", "誰"),
                                  ("さんずいにあお", "清"), ("りなっくす", "Linux"), ("とろえき", "土呂駅"), ("かお", "(^o^)"), ("かおもじ", "＼(^o^)／")] {
            type(reading)
            let start = DispatchTime.now()
            composer.loadAll()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
            check(composer.candidates.contains(wanted), "\(reading) → \(wanted) (全 \(composer.candidates.count) 件 \(Int(ms))ms): "
                + composer.candidates.prefix(6).joined(separator: " / "))
            composer.commit()
        }
        // 足した語は、一覧を開かなくても帯に出て、文の頭ではいつもの変換より先に出ない
        for reading in ["わら", "わらい"] {
            field.text = ""
            composer.enterField()
            type(reading)
            let shown = composer.candidates
            check(shown.contains("(笑)") && shown.contains("（笑）") && !shown[0].contains("笑)") && !shown[0].contains("笑）"),
                  "\(reading): " + shown.joined(separator: " / "))
            composer.choose(shown.firstIndex(of: "(笑)")!)
            check(field.text.hasSuffix("(笑)"), "\(reading) → " + field.text.suffix(3))
        }
        type("はし")
        composer.space()
        print("     意味:", composer.candidates[composer.selected!], composer.meaning ?? "なし")
        composer.commit()
        type("きょうはいいてんきですね")
        let start = DispatchTime.now()
        composer.loadAll()
        print("     長い文の全候補:", composer.candidates.count, "件", (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000, "ms")
        composer.commit()
    }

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
            composer.enterField()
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
