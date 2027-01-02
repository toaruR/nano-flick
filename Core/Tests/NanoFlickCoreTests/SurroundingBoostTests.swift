// SPDX-License-Identifier: MIT

import Testing
@testable import NanoFlickCore

@Suite("入力欄内の既出語ブースト")
struct SurroundingBoostTests {
    @Test("2文字以上の非ひらがな候補のみ対象にする")
    func eligibilityFiltersShortAndHiraganaOnly() {
        #expect(!SurroundingBoost.isEligible(""))
        #expect(!SurroundingBoost.isEligible("私"))
        #expect(!SurroundingBoost.isEligible("A"))
        #expect(!SurroundingBoost.isEligible("ア"))
        #expect(!SurroundingBoost.isEligible("\u{29E3D}")) // 𩸽 (1文字)
        #expect(!SurroundingBoost.isEligible("こと"))
        #expect(!SurroundingBoost.isEligible("さいとう"))
        #expect(!SurroundingBoost.isEligible("さーばー"))
        #expect(!SurroundingBoost.isEligible("123"))
        #expect(!SurroundingBoost.isEligible("。。"))

        #expect(SurroundingBoost.isEligible("斎藤"))
        #expect(SurroundingBoost.isEligible("行う"))
        #expect(SurroundingBoost.isEligible("サーバー"))
        #expect(SurroundingBoost.isEligible("ｻｰﾊﾞｰ"))
        #expect(SurroundingBoost.isEligible("API"))
        #expect(SurroundingBoost.isEligible("v2"))
        #expect(SurroundingBoost.isEligible("\u{29E3D}魚"))
    }

    @Test("1位は奪わず2位付近へブーストする")
    func boostsWithoutStealingFirst() {
        let candidates = ["佐藤", "斉藤", "斎藤", "さいとう"]
        let boosted = SurroundingBoost.boost(candidates, insertAt: 1, before: "先日の会議で斎藤さんと話した。", after: "")
        #expect(boosted == ["佐藤", "斎藤", "斉藤", "さいとう"])
    }

    @Test("カーソル後ろの一致でも長い候補を優先してブーストする")
    func boostsAfterCursorPreferringLongerMatch() {
        let candidates = ["さーばー", "サーバ", "サーバー"]
        let boosted = SurroundingBoost.boost(candidates, insertAt: 1, before: "", after: "のサーバー設定を見直す")
        #expect(boosted == ["さーばー", "サーバー", "サーバ"])
    }

    @Test("ユーザー辞書登録語の直後に挿入し、index 0 は絶対に動かさない")
    func respectsAnchorAndNeverStealsIndexZero() {
        let candidates = ["佐藤", "齊藤", "斉藤", "斎藤"]
        #expect(SurroundingBoost.boost(candidates, insertAt: 2, before: "斎藤様", after: "") == ["佐藤", "齊藤", "斎藤", "斉藤"])
        #expect(SurroundingBoost.boost(["佐藤", "斉藤", "斎藤"], insertAt: 0, before: "斎藤", after: "") == ["佐藤", "斎藤", "斉藤"])
    }

    @Test("カーソルに近い順で最大3件までブーストする")
    func prefersCloserOccurrenceAndCapsAtThree() {
        let candidates = ["一位", "候補A", "候補B", "候補C", "候補D", "候補E"]
        let before = "候補Aは遠い。候補Bも少し前。候補Cは直前"
        let after = "候補Dは直後。候補Eは少し後。"
        let boosted = SurroundingBoost.boost(candidates, insertAt: 1, before: before, after: after)
        #expect(boosted[0] == "一位")
        #expect(Array(boosted[1..<4]) == ["候補D", "候補C", "候補E"])
        #expect(Array(boosted[4..<6]) == ["候補A", "候補B"])
    }

    @Test("前後800文字より外の一致と英数字の語途中一致は無視する")
    func respectsWindowAndAsciiBoundaries() {
        let padding = String(repeating: "あ", count: SurroundingBoost.maxWindow + 10)
        let candidates = ["佐藤", "斉藤", "斎藤"]
        #expect(SurroundingBoost.boost(candidates, insertAt: 1, before: "斎藤" + padding, after: padding + "斎藤") == candidates)

        let ascii = ["案", "an", "app", "API"]
        #expect(SurroundingBoost.boost(ascii, insertAt: 1, before: "android app のAPI連携", after: "") == ["案", "API", "app", "an"])
    }

    @Test("既に上位にある長い候補の一部としての一致だけではブーストしない")
    func ignoresMatchOnlyCoveredByHigherCandidate() {
        let candidates = ["二本松", "にほん", "日本", "二本"]
        #expect(SurroundingBoost.boost(candidates, insertAt: 2, before: "二本松", after: "") == candidates)
        #expect(SurroundingBoost.boost(candidates, insertAt: 2, before: "二本松で二本買った", after: "") == ["二本松", "にほん", "二本", "日本"])
    }

    @Test("辞書(extras)にのみある難読語も一致すれば2位へ入り、未一致のextrasは増やさない")
    func boostsRareWordFromExtrasOnlyWhenMatched() {
        let engineTop = ["周旋", "終戦", "秋扇"]
        let lexiconSurfaces = ["周旋", "終戦", "鞦韆", "衆選"]
        let boosted = SurroundingBoost.boostWithExtras(
            engineTop, extras: lexiconSurfaces, insertAt: 1, before: "公園の鞦韆。", after: ""
        )
        #expect(boosted.candidates == ["周旋", "鞦韆", "終戦", "秋扇"])
        #expect(boosted.promotedCount == 1)

        let noMatch = SurroundingBoost.boostWithExtras(
            engineTop, extras: lexiconSurfaces, insertAt: 1, before: "今日は晴れ", after: ""
        )
        #expect(noMatch.candidates == engineTop)
        #expect(noMatch.promotedCount == 0)
    }

    @MainActor
    @Test("Composer は通常欄で前後文脈の候補を2位へ上げ、予測より前に置き、privateField では無効にする")
    func composerIntegrationAndPrivateFieldGuard() {
        final class FakeTarget: TextTarget {
            var textBefore: String
            var textAfter: String
            var hasText = true
            var isPrivateField: Bool
            init(before: String, after: String, isPrivate: Bool) {
                self.textBefore = before
                self.textAfter = after
                self.isPrivateField = isPrivate
            }
            func setMarked(_ text: String, caret: Int) {}
            func insert(_ text: String) { textBefore += text }
            func deleteBackward() {}
            func moveCaret(by offset: Int) {}
            func unmark() {}
        }

        let converter = Composer.Converter(
            start: { _ in },
            wait: { _ in ["佐藤", "斉藤", "斎藤"] }
        )

        let normalTarget = FakeTarget(before: "会議の担当は斎藤です。", after: "", isPrivate: false)
        let normal = Composer(target: normalTarget, converter: converter)
        normal.dictionary.add(.init(reading: "さいとうさん", text: "斎藤さん")!)
        for ch in "さいとう" { normal.type(ch) }
        normal.settle()
        // index 0 = 佐藤, index 1 = 斎藤 (boosted before prefix prediction 斎藤さん)
        #expect(normal.candidates.prefix(3) == ["佐藤", "斎藤", "斎藤さん"])
        normal.space()
        #expect(normal.shown == "斎藤")

        let privateTarget = FakeTarget(before: "会議の担当は斎藤です。", after: "", isPrivate: true)
        let secret = Composer(target: privateTarget, converter: converter)
        for ch in "さいとう" { secret.type(ch) }
        secret.settle()
        #expect(secret.candidates.prefix(3) == ["佐藤", "斉藤", "斎藤"])
    }

    @MainActor
    @Test("iOS で改行後に documentContextBeforeInput が前の行を返さなくても同じ欄内の既出語をブーストする")
    func composerBoostsAcrossNewlinesWhenTextBeforeOnlyReturnsCurrentLine() {
        final class LineOnlyTarget: TextTarget {
            var fullText = ""
            var textBefore: String {
                // iOS の UITextView のように改行後は現在行（改行文字のみ）を返す振る舞いを再現
                if let nl = fullText.lastIndex(of: "\n") { return String(fullText[nl...]) }
                return fullText
            }
            var textAfter = ""
            var hasText: Bool { !fullText.isEmpty }
            func setMarked(_ text: String, caret: Int) {}
            func insert(_ text: String) { fullText += text }
            func deleteBackward() { if !fullText.isEmpty { fullText.removeLast() } }
            func moveCaret(by offset: Int) {}
            func unmark() {}
        }

        let target = LineOnlyTarget()
        target.fullText = "公園の鞦韆。"
        let converter = Composer.Converter(
            start: { _ in },
            wait: { _ in ["終戦", "周旋", "集線", "鞦韆"] }
        )
        let composer = Composer(target: target, converter: converter)
        composer.enterField()
        // 改行すると target.textBefore は "\n" だけになる
        composer.insertDirectly("\n")
        #expect(target.textBefore == "\n")
        for ch in "しゅうせん" { composer.type(ch) }
        composer.settle()
        #expect(composer.candidates.prefix(2) == ["終戦", "鞦韆"])

        // 欄が空になったら履歴も消える
        composer.commit()
        target.fullText = ""
        composer.dropIfLost(isNotified: true)
        for ch in "しゅうせん" { composer.type(ch) }
        composer.settle()
        #expect(composer.candidates.prefix(2) == ["終戦", "周旋"])
    }
}
