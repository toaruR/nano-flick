// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@MainActor
struct PhraseLinksTests {
    private let links = PhraseLinks()
    private var next: [String] { links.continuations.map(\.text) }

    /// 文節に分けられなかった確定。文のつながりだけを覚える。
    private func say(_ text: String) {
        links.resolve(links.commit(text, as: text), phrases: [])
    }

    private func say(phrases: [String]) {
        let text = phrases.joined()
        links.resolve(links.commit(text, as: text), phrases: phrases.map { Phrase(reading: $0, text: $0) })
    }

    @Test func whatFollowedBeforeIsOffered() {
        let greeting = ("まいどおせわになっております。", "毎度お世話になっております。")
        links.resolve(links.commit(greeting.0, as: greeting.1), phrases: [])
        #expect(next.isEmpty)
        links.resolve(links.commit("まるまるしょうじのさとうです。", as: "○○商事の佐藤です。"), phrases: [])
        say("つきましては")
        links.breakChain()
        #expect(next.isEmpty)
        // 句読点があってもなくても同じ
        links.resolve(links.commit("まいどおせわになっております", as: "毎度お世話になっております"), phrases: [])
        #expect(links.continuations == [Phrase(reading: "まるまるしょうじのさとうです", text: "○○商事の佐藤です")])
        // 選んだ続きを確定すると、その続きが出る
        say("○○商事の佐藤です")
        #expect(next == ["つきましては"])
    }

    @Test func forgottenLinkDoesNotComeBackByUndo() {
        say("甲")
        say("乙")
        links.breakChain()
        say("甲")
        #expect(next == ["乙"])
        links.forget("乙")
        #expect(next.isEmpty && links.isEmpty)
        // 次の確定を取り消すと覚え直すが、消したものは戻らない
        let id = links.commit("丙", as: "丙")
        links.resolve(id, phrases: [])
        #expect(links.undo(id))
        #expect(next.isEmpty)
        // また続けて使えば覚える
        say("乙")
        links.breakChain()
        say("甲")
        #expect(next == ["乙"])
    }

    @Test func sentencesInOneCommitAreLinked() {
        say("お世話になります。鈴木です！？よろしくお願いします")
        links.breakChain()
        say("お世話になります")
        #expect(next == ["鈴木です"])
        say("鈴木です")
        #expect(next == ["よろしくお願いします"])
        // 読みと表記で文の数が違えば、分けない
        links.breakChain()
        _ = links.commit("あ。いう", as: "亜伊宇")
        #expect(links.links.count == 2)
    }

    @Test func phrasesAreLinkedAcrossCommits() {
        say(phrases: ["お世話に", "なっております。"])
        say(phrases: ["○○商事の", "佐藤です"])
        links.breakChain()
        // 文は違っても、最後の文節が同じなら出る
        say(phrases: ["大変", "なっております"])
        #expect(next == ["○○商事の"])
        say(phrases: ["○○商事の"])
        #expect(next == ["佐藤です"])
        // つながりが切れていれば、またいで覚えない
        links.breakChain()
        say(phrases: ["了解です"])
        #expect(!links.links.contains { $0.text == "了解です" })
    }

    @Test func phrasesAreLinkedInTheOrderOfCommits() {
        let first = links.commit("いち", as: "一番"), second = links.commit("に", as: "二番")
        links.breakChain()
        let third = links.commit("さん", as: "三番")
        links.resolve(third, phrases: [Phrase(reading: "さん", text: "三番")])
        links.resolve(second, phrases: [Phrase(reading: "に", text: "二番")])
        #expect(!links.links.contains { $0.kind == .phrase })
        links.resolve(first, phrases: [Phrase(reading: "いち", text: "一番")])
        let learned = links.links.filter { $0.kind == .phrase }
        #expect(learned.map(\.before) == ["一番"] && learned.map(\.text) == ["二番"])
    }

    @Test func phrasesComeAfterSentencesOnceSplit() {
        say(phrases: ["朝の", "挨拶"])
        say(phrases: ["今日の", "予定"])
        links.breakChain()
        let id = links.commit("朝の挨拶", as: "朝の挨拶")
        #expect(next == ["今日の予定"])
        links.resolve(id, phrases: [Phrase(reading: "朝の", text: "朝の"), Phrase(reading: "挨拶", text: "挨拶")])
        #expect(next == ["今日の予定", "今日の"])
        // 分けられなければ、前の文節の続きを出さない
        say("謎の文")
        #expect(next.isEmpty)
    }

    @Test func sameTextIsOfferedOnce() {
        for text in ["甲社", "乙社", "丙社", "丁社"] {
            say(phrases: ["株式会社"])
            say(phrases: [text])
            links.breakChain()
        }
        say(phrases: ["株式会社"])
        // 文の続きは 3 件まで。残りは文節の続きから出る
        #expect(next == ["丁社", "丙社", "乙社", "甲社"])
    }

    @Test func newHabitReplacesTheOldOne() {
        func use(_ text: String) {
            links.breakChain()
            say("お世話になっております")
            say(text)
        }
        func offered() -> [String] {
            links.breakChain()
            say("お世話になっております")
            return next
        }
        for _ in 0..<20 { use("旧社の佐藤です") }
        #expect(links.links.map(\.strength) == [PhraseLinks.maxStrength])
        use("新社の佐藤です")
        use("新社の佐藤です")
        #expect(offered() == ["旧社の佐藤です", "新社の佐藤です"])
        use("新社の佐藤です")
        #expect(offered() == ["新社の佐藤です", "旧社の佐藤です"])
        for _ in 0..<9 { use("新社の佐藤です") }
        #expect(links.links.map(\.strength).sorted() == [1, PhraseLinks.maxStrength])
    }

    @Test func longTextsAreNotKept() {
        let long = String(repeating: "長", count: ConversionMemory.maxReading + 1)
        say("前の文")
        say(phrases: [long, "短い文節", "次の文節"])
        say("後の文")
        let kept = links.links.map { $0.before + $0.text }
        #expect(kept == ["短い文節次の文節"]) // 中の文節のつながりだけ
    }

    @Test func thingsNotWorthOfferingAreSkipped() {
        say("質問です")
        say("はい") // 打つ手間が減らない
        #expect(links.isEmpty)
        say("了解です")
        say("了解です")
        #expect(links.links.map(\.text) == ["了解です"] && links.links.map(\.before) == ["はい"])
        say("。")
        #expect(links.links.count == 1)
    }

    @Test func oldOnesAreForgottenByKind() {
        for i in 0...PhraseLinks.phraseLimit + 1 { say(phrases: ["語\(i)"]) }
        #expect(links.links.count(where: { $0.kind == .sentence }) == PhraseLinks.sentenceLimit)
        #expect(links.links.count(where: { $0.kind == .phrase }) == PhraseLinks.phraseLimit)
        #expect(links.links.last?.text == "語\(PhraseLinks.phraseLimit + 1)")
        #expect(!links.links.contains { $0.before == "語0" })
    }

    @Test func survivesSavingAndIgnoresUnknownData() throws {
        var saved: Data?
        links.onChange = { saved = $0 }
        say("一番")
        #expect(saved == nil) // 覚えたものがなければ保存しない
        say("二番")
        let data = try #require(saved)
        #expect(PhraseLinks(data).links == links.links)
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""version":1"#, with: #""version":2"#)
        #expect(newer.contains(#""version":2"#) && PhraseLinks(Data(newer.utf8)).isEmpty)
        #expect(PhraseLinks(Data("x".utf8)).isEmpty)
    }

    @Test func clearingForgetsWhatIsStillBeingSplit() {
        var saved: Data?
        say(phrases: ["一番"])
        let id = links.commit("二番", as: "二番")
        links.onChange = { saved = $0 }
        links.clear()
        links.resolve(id, phrases: [Phrase(reading: "二番", text: "二番")])
        say(phrases: ["三番"])
        #expect(links.isEmpty && saved != nil && PhraseLinks(saved).isEmpty)
    }

    @Test func memorySplitsTextIntoPhrases() {
        let memory = ConversionMemory()
        let clauses = [Clause(length: 3, text: "なって"), Clause(length: 4, text: "おります"), Clause(length: 1, text: "。"),
                       Clause(length: 4, text: "つきまし"), Clause(length: 2, text: "ては")]
        let reading = "なっております。つきましては"
        #expect(memory.phrases(reading, as: reading, clauses: clauses).map(\.text) == ["なっております。", "つきましては"])
        #expect(memory.phrases(reading, as: "別の表記", clauses: clauses).isEmpty)
        #expect(memory.phrases(reading, as: reading, clauses: []).isEmpty)
    }

    @Test func undoneCommitsLeaveNoTrace() {
        say(phrases: ["一番", "二番"])
        say(phrases: ["三番"])
        // 文と文節の間の順番は、出す順に関わらない
        func kept() -> [[PhraseLinks.Link]] { [PhraseLinks.Kind.sentence, .phrase].map { kind in links.links.filter { $0.kind == kind } } }
        let before = kept(), offered = next
        let id = links.commit("四番", as: "四番")
        links.resolve(id, phrases: [Phrase(reading: "四番", text: "四番")])
        #expect(kept() != before)
        #expect(links.undo(id) && kept() == before && next == offered)
        #expect(!links.undo(id)) // 2 回は取り消せない
        say(phrases: ["五番"])
        #expect(links.links.filter { $0.text == "五番" }.map(\.before) == ["三番", "三番"])
    }

    /// 結果が届く順番や取り消しが入り混じっても、残った確定だけを順に覚えたのと同じになる。
    @Test func undoMatchesStartingOver() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            let links = PhraseLinks()
            var kept: [(id: Int, text: String, breaks: Bool)] = [], waiting: [(id: Int, text: String)] = []
            func phrases(_ text: String) -> [Phrase] { text.split(separator: "、").map { Phrase(reading: String($0), text: String($0)) } }
            var breaks = false
            for _ in 0..<40 {
                switch Int.random(in: 0..<10, using: &random) {
                case 0:
                    links.breakChain()
                    breaks = true
                case 1, 2:
                    guard !breaks, let last = kept.last, links.undo(last.id) else { continue }
                    kept.removeLast()
                    breaks = last.breaks
                case 3, 4, 5:
                    guard let i = waiting.indices.randomElement(using: &random) else { continue }
                    let one = waiting.remove(at: i)
                    links.resolve(one.id, phrases: phrases(one.text))
                default:
                    let text = (0..<Int.random(in: 1...3, using: &random)).map { _ in "語\(Int.random(in: 0..<5, using: &random))" }.joined(separator: "、")
                    let id = links.commit(text, as: text)
                    kept.append((id, text, breaks))
                    waiting.append((id, text))
                    breaks = false
                }
            }
            for one in waiting { links.resolve(one.id, phrases: phrases(one.text)) }
            let fresh = PhraseLinks()
            for one in kept {
                if one.breaks { fresh.breakChain() }
                fresh.resolve(fresh.commit(one.text, as: one.text), phrases: phrases(one.text))
            }
            for kind in [PhraseLinks.Kind.sentence, .phrase] {
                #expect(links.links.filter { $0.kind == kind } == fresh.links.filter { $0.kind == kind })
            }
        }
    }

    @Test func oldCommitsCannotBeUndone() {
        var ids: [Int] = []
        for i in 0...PhraseLinks.undoLimit {
            let id = links.commit("語\(i)", as: "語\(i)")
            links.resolve(id, phrases: [])
            ids.append(id)
        }
        for id in ids.dropFirst().reversed() { #expect(links.undo(id)) }
        #expect(!links.undo(ids[0]) && links.isEmpty)
    }
}
