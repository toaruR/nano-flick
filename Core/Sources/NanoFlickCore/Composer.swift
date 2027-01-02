// SPDX-License-Identifier: MIT

import Foundation

/// 入力欄。iOS では UITextDocumentProxy。
@MainActor
public protocol TextTarget: AnyObject {
    /// カーソルより前の文。未確定を含む入力欄と、含まない入力欄がある (iOS 27 の標準の入力欄は含まない)。
    var textBefore: String { get }
    /// カーソルより後ろの文。
    var textAfter: String { get }
    /// 未確定も含めて、入力欄に文字がある。
    var hasText: Bool { get }
    /// 未確定の文字を置き換え、カーソルをその中の `caret` (UTF-16) に置く。
    func setMarked(_ text: String, caret: Int)
    /// 未確定があれば置き換えて確定し、なければそのまま入れる。
    func insert(_ text: String)
    func deleteBackward()
    /// 範囲を選択している。
    var hasSelection: Bool { get }
    /// パスワード欄やワンタイムコードなど、周辺文脈を候補ブーストに使わない欄。
    var isPrivateField: Bool { get }
    func moveCaret(by offset: Int)
    /// 未確定の文字を、今のまま入力欄に残して終わらせる。
    func unmark()
}

public extension TextTarget {
    var hasSelection: Bool { false }
    var isPrivateField: Bool { false }
}

public struct ConversionRequest: Sendable, Equatable {
    public let id: Int
    /// 未確定より前の文。変換の手がかりにする。
    public let context: String
    public let reading: String
}

/// 文節。`length` は読みの文字数。
public struct Clause: Sendable, Equatable {
    public let length: Int
    public var text: String
    /// 別の表記を選んだときの、元の表記。
    var plain: String?
    /// 補正候補を選んだときに学習に使う読み。
    var correctedReading: String?

    public init(length: Int, text: String) {
        self.length = length
        self.text = text
    }
}

/// 文節に分けて直す機能。同時に 1 つの未確定だけを扱う。
public protocol ClauseEditing: AnyObject {
    /// `shown` と同じ変換結果を文節に分ける。できなければ nil。
    func openClauses(_ request: ConversionRequest, shown: String) -> [Clause]?
    /// 文節の終わりを `delta` 文字動かし、後ろを変換し直した全体を返す。動かせなければ nil。
    func resizeClause(_ index: Int, by delta: Int) -> [Clause]?
    func clauseOptions(_ index: Int) -> [String]
    /// 読み全体を 1 つとみなした候補をすべて返す。
    func allOptions(_ request: ConversionRequest, shown: String) -> [String]
    func closeClauses()
    /// `shown` を文節に分ける。入力を待たせないように裏で行い、直している文節には触らない。できなければ空。
    func splitClauses(_ request: ConversionRequest, shown: String, completion: @escaping @MainActor @Sendable ([Clause]) -> Void)
}

/// 打ったかなを溜めて変換し、未確定の文字と候補を管理する。UIKit に依存しない。
///
/// 変換は別スレッドで進む。打った字はすぐ見せ、結果が届いたら置き換える。
@MainActor
public final class Composer {
    public struct Converter {
        /// 変換を頼む。結果は `receive` に渡す。
        public var start: (ConversionRequest) -> Void
        /// 終わるまで待って変換する。まだ使えなければ nil。
        public var wait: (ConversionRequest) -> [String]?

        public init(start: @escaping (ConversionRequest) -> Void, wait: @escaping (ConversionRequest) -> [String]?) {
            self.start = start
            self.wait = wait
        }
    }

    /// 未確定の長さの上限。時間とメモリは長さの 2 乗に近い形で増えるので、超えたら確定して続ける。
    static let maxReading = 80
    /// 変換の手がかりに使う、前の文の長さ。
    static let contextLength = 40
    /// 入力欄の文脈は遅れて届くので、自分の編集からこの秒数は信用しない。
    static let settleTime = 0.3
    /// 手が止まってから、未確定の印を外すまでの秒数。
    static let releaseTime = 0.4
    /// 印を外したあと、空白を入れるまでと、消すまでの秒数。
    static let cleanTime = 0.05
    /// 印を外す書き込みと空白を消す書き込みのあと、次に書くまで空ける秒数。
    static let quietTime = 0.04

    public private(set) var reading: [Character] = []
    /// `reading` の各字を打ったときの、隣のキーのかな。境目から離れていたか、あとで直した字は nil。
    private var nearby: [NearKana?] = []
    public private(set) var candidates: [String] = []
    /// 選んでいる候補。「変換」を押すまでは nil。
    public private(set) var selected: Int?
    /// 入力欄に見せている未確定の文字。
    public private(set) var shown = ""
    /// 文節を直している間だけ入っている。
    public private(set) var clauses: [Clause] = []
    /// 直している文節。
    public private(set) var clause: Int?
    private var clauseOptions: [String] = []
    private var clauseCorrections: [String: ConversionMemory.Prediction] = [:]
    /// 読みを直している間の、読みの中のカーソル。入力欄には変換前のかなを見せる。
    public private(set) var readingCaret: Int?
    public var onUpdate: (() -> Void)?
    public var isComposing: Bool { !reading.isEmpty }
    /// 直前の確定の続きを、候補の帯に出している。
    public var isPredictingNext: Bool { !isComposing && completions.isEmpty && !continuations.isEmpty }
    /// 続きの予測をする。false の間は、つながりを覚えもしない。
    public var predictsNext = true {
        didSet { if !predictsNext { breakChain() } }
    }

    /// false の間は、打ったかなをそのまま入れる。読みを書く欄で使う。
    public var convertsKana = true {
        didSet {
            guard convertsKana != oldValue else { return }
            if isComposing { abandon() }
            committedContext = nil
            breakChain()
        }
    }

    /// 利用者が登録した語。
    public var dictionary = UserDictionary()

    /// 候補の帯に出すもの。文節を直している間は、その文節の候補。
    public var choices: [String] { !isComposing ? (completions.isEmpty ? continuations.map(\.text) : completions) : readingCaret != nil ? [] : clause == nil ? candidates : clauseOptions }
    public var chosen: Int? {
        guard let clause else { return selected }
        return clauseOptions.firstIndex(of: clauses[clause].text)
    }
    /// 選んでいる候補の意味。
    public var meaning: String? {
        let text = clause.map { clauses[$0].text } ?? selected.map { candidates[$0] }
        return text.flatMap { lookup?.meaning(of: $0) }
    }
    /// 直している文節より前と、その文節の表記。カーソルはこの終わりに置く。
    private var shownToCaret: String { readingCaret.map { String(reading.prefix($0)) } ?? clause.map { joined(...$0) } ?? shown }

    private unowned let target: TextTarget
    private let converter: Converter
    private let editor: ClauseEditing?
    private let lookup: LookupDictionary?
    private let lexicon: Lexicon?
    private let memory: ConversionMemory?
    /// 続けて確定したもののつながり。なければ、続きの予測をしない。
    private let links: PhraseLinks?
    /// 何も打っていないときに出す、直前の確定の続き。
    private var continuations: [Phrase] = []
    /// 続けて確定した分。つながりが切れたら空にする。
    private var trail: [Piece] = []
    /// `trail` が欄にあると確かめたときの、カーソルより前の文。変わったらカーソルが動いている。
    private var trailContext: String?
    /// 前に選んだ表記を先頭に出さなかった場合の、最初の候補。
    private var plain = ""
    /// 変換エンジンが返したまま。学習を消したあとに、候補を並べ直すのに使う。
    private var answer: [String] = []
    /// 候補のうち、変換エンジンが返した数。
    private var converted = 0
    /// 読みの途中で出した、登録した語と前に使った語。候補の `firstPrediction` 番目から並べる。
    private var predictions: [ConversionMemory.Prediction] = []
    /// 最初の変換と、読みを打ち終えた登録語の後ろ。
    private var firstPrediction = 1
    /// 読みの誤りを直した候補。選んだら、直した読みで覚える。
    private var corrections: [String: ConversionMemory.Prediction] = [:]
    /// 変換を待っている間に、前の読みの候補を選んだ。
    private var isStaleChoice = false
    private var hasAll = false
    /// 直接打っている英単語と、その続きの候補。
    private var word = ""
    private var completions: [String] = []
    private let now: () -> Double
    private var context = ""
    private var surroundingBefore = ""
    private var surroundingAfter = ""
    /// 改行後に documentContextBeforeInput が前の行を返さない iOS 欄向けの、同じ欄内の直近文脈（最大 800 文字）。
    private var fieldHistory = ""
    private var requestId = 0
    /// 今の読みの変換結果がまだ届いていない。
    private var isWaiting = false
    private var lastEdit = -Double.infinity
    /// 自分で確定した直後の文脈。入力欄から読めるようになるまでの代わり。
    private var committedContext: String?
    /// 今の未確定を打ち始めたときの、カーソルより前の文。
    private var base = ""
    /// 今の未確定が欄にあると、文脈から一度は確かめた。
    private var wasPresent = false
    /// この欄の文脈は未確定を含む。
    private var includesMarked = false
    /// 今の未確定の間に、欄に文字があった。
    private var hadText = false
    /// 印を外して、普通の文字として欄に置いた未確定。
    private var loose: String?
    /// `loose` が欄にあると確かめたときの、カーソルより前の文。変わったらカーソルが動いている。
    private var looseContext: String?
    /// 印の名残を消している途中。
    private var isCleaning = false
    /// 名残を消すための空白が、`loose` のすぐ後ろにある。
    private var hasPad = false
    /// 印を外す書き込みか、空白を消す書き込みをした時刻。
    private var looseEdit = -Double.infinity
    /// 書き込みの間を空けるために待たせている操作。
    private var held: [@MainActor () -> Void] = []
    /// ⌫ を滑らせて選んでいる、消す範囲。
    private struct Erasing {
        /// 始めたときの `erasable`。
        let text: String
        /// 選んだ範囲を、離す前から入力欄に映す。
        let isLive: Bool
        /// 末尾から選んでいる文字数と、そのうち入力欄から消してある数。
        var count = 0, removed = 0
        /// 欄に文字があるのを確かめた。空になったら、送信されたとみなす。
        var sawText = false
    }
    private var erasing: Erasing?
    private let after: (Double, @escaping @MainActor () -> Void) -> Void
    /// この欄からは、置いた文字を読み取れない。
    private var cannotRelease = false

    public init(target: TextTarget, converter: Converter, editor: ClauseEditing? = nil, lookup: LookupDictionary? = nil, lexicon: Lexicon? = nil,
                memory: ConversionMemory? = nil, links: PhraseLinks? = nil, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
                after: @escaping (Double, @escaping @MainActor () -> Void) -> Void = { delay, work in
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
                }) {
        self.target = target
        self.converter = converter
        self.editor = editor
        self.lookup = lookup
        self.lexicon = lexicon
        self.memory = memory
        self.links = links
        self.now = now
        self.after = after
    }

    // MARK: - キー

    /// `near` は、キーの境目の近くを押したときの、隣のキーのかな。
    public func type(_ c: Character, near: NearKana? = nil) {
        dropIfLost()
        if let caret = readingCaret {
            guard reading.count < Self.maxReading else { return }
            reading.insert(c, at: caret)
            nearby.insert(nil, at: caret)
            showReading(caret: caret + 1)
            return
        }
        if selected != nil || clause != nil || reading.count >= Self.maxReading { commit() }
        if !isComposing, !convertsKana {
            // すぐ後の濁点や削除で使えるよう、書いたあとの文を控える
            let before = currentText()
            insertDirectly(String(c))
            edited(context: before + String(c))
            return
        }
        if !isComposing {
            // 記号だけを変換しても意味がないので、文の途中でなければそのまま入れる
            guard Kana.isKana(c) || Kana.isASCIIAlphanumeric(c) || startsDomain(String(c)) else {
                insertDirectly(String(c))
                return
            }
            base = currentText()
            context = Self.usable(base)
            if !target.isPrivateField && convertsKana {
                let rawBefore = target.textBefore.count >= base.count ? target.textBefore : base
                observeFieldContext(rawBefore)
                surroundingBefore = fieldHistory.isEmpty ? SurroundingBoost.clipBefore(rawBefore) : fieldHistory
                surroundingAfter = SurroundingBoost.clipAfter(target.textAfter)
            } else {
                fieldHistory = ""
                surroundingBefore = ""
                surroundingAfter = ""
            }
        }
        setWord("")
        reading.append(c)
        nearby.append(near?.character == c ? nil : near)
        show(shown + String(c))
        requestConversion()
    }

    /// 英数キーの字。英数字からも未確定を始める。
    public func typeText(_ text: String) {
        dropIfLost()
        guard isComposing || text.first.map(Kana.isASCIIAlphanumeric) == true || startsDomain(text) else { return insertDirectly(text) }
        for c in text { type(c) }
    }

    /// 先に確定した名前に続く「@」。ドメインの候補を出せるように、未確定を始める。
    private func startsDomain(_ text: String) -> Bool { text == "@" && currentText().last.map(MailDomain.isName) == true }

    /// 英字や数字など。未確定があれば確定して、その後ろに入れる。
    public func insertDirectly(_ text: String) {
        dropIfLost()
        guard isComposing else {
            observeFieldContext(target.textBefore)
            extendWord(with: text)
            target.insert(text)
            appendFieldCommit(text)
            edited(context: nil)
            extendTrail(with: text)
            return
        }
        // 確定と文字を別々に入れると、iOS では順番が入れ替わることがある
        finish(with: text)
        extendWord(with: text)
    }

    /// 直前のかなに濁点か半濁点を付ける。mark がなければ順送りする。
    public func modifyLast(_ mark: KanaMark? = nil) {
        func modified(_ c: Character) -> Character? {
            if let mark { Kana.adding(mark, to: c) } else { Kana.next(after: c) }
        }
        dropIfLost()
        guard isComposing else {
            let before = currentText()
            guard let last = before.last, let next = modified(last) else { return }
            target.deleteBackward()
            target.insert(String(next))
            edited(context: before.dropLast() + String(next))
            breakChain()
            return
        }
        if let caret = readingCaret {
            guard caret > 0, let next = modified(reading[caret - 1]) else { return }
            reading[caret - 1] = next
            nearby[caret - 1] = nil
            showReading(caret: caret)
            return
        }
        guard selected == nil, clause == nil, let next = modified(reading.last!) else { return }
        reading[reading.count - 1] = next
        nearby[reading.count - 1] = nil
        replaceReading()
    }

    public func delete() {
        dropIfLost()
        guard isComposing else {
            setWord(String(word.dropLast()))
            let before = convertsKana ? nil : currentText()
            target.deleteBackward()
            edited(context: before.map { String($0.dropLast()) })
            shrinkTrail()
            return
        }
        if let caret = readingCaret, reading.count > 1 {
            guard caret > 0 else { return }
            reading.remove(at: caret - 1)
            nearby.remove(at: caret - 1)
            showReading(caret: caret - 1)
            return
        }
        if readingCaret == 0 { return }
        if selected != nil || clause != nil {
            // 候補選びや文節の直しをやめて、最初の変換に戻す
            selected = nil
            leaveClauses()
            show(candidates[0])
            onUpdate?()
            return
        }
        shortenReading(by: 1)
    }

    /// 読みを末尾から消して変換し直す。すべて消したら、未確定を終わらせる。
    private func shortenReading(by count: Int) {
        reading.removeLast(count)
        nearby.removeLast(count)
        guard isComposing else {
            let before = context, wasLoose = loose != nil
            takeBack()
            reset()
            if !wasLoose { target.setMarked("", caret: 0) }
            edited(context: before)
            onUpdate?()
            return
        }
        replaceReading()
    }

    /// ⌫ を滑らせて消せる文。未確定の間は、カーソルより前の読み。
    public var erasable: String {
        isComposing ? String(reading.prefix(readingCaret ?? reading.count)) : currentText()
    }

    /// 消す範囲を選んでいる間の、選べる文と、末尾から選んでいる文字数。
    public var erasure: (text: String, count: Int)? { erasing.map { ($0.text, $0.count) } }

    /// ⌫ を滑らせ始めた。終えるまで、`slideErase` で選んだ分だけ入力欄の文を短く見せる。
    public func beginErase() {
        dropIfLost()
        guard erasing == nil else { return }
        // 範囲を選択していると、最初の 1 回の削除は選択した分を消す。戻せなくなるので、離すまで欄に触らない
        erasing = Erasing(text: erasable, isLive: isComposing || !target.hasSelection)
    }

    /// 消す文字数を選び直した。減らしたら、消した分を入れ直す。欄が変わって取り消したあとは何もしない。
    public func slideErase(to count: Int) {
        dropIfLost()
        guard let old = erasing else { return }
        erasing!.count = min(old.text.count, max(0, count))
        if old.isLive { showErasure(erasing!.count) }
    }

    /// ⌫ を離した。`commits` が false なら、元の文に戻す。
    public func endErase(commits: Bool) {
        dropIfLost()
        guard let last = erasing else { return }
        let count = last.count
        guard commits, count > 0 else {
            stopErasing()
            // 選んでいる間に届いた結果は捨てている
            if isComposing, isWaiting { requestConversion() }
            return
        }
        erasing = nil
        guard isComposing else {
            if !last.isLive {
                guard currentText().hasSuffix(last.text.suffix(count)) else { return }
                for _ in 0..<count { target.deleteBackward() }
                edited(context: String(last.text.dropLast(count)))
            }
            setWord(String(word.dropLast(count)))
            for _ in 0..<count { shrinkTrail() }
            return
        }
        hadText = hadText && last.sawText
        shown = remaining(after: count).text
        if let caret = readingCaret, count < reading.count {
            reading.removeSubrange(caret - count..<caret)
            nearby.removeSubrange(caret - count..<caret)
            showReading(caret: caret - count)
            return
        }
        // 候補選びや文節の直しをしていたら、やめて変換し直す
        selected = nil
        leaveClauses()
        shortenReading(by: count)
    }

    /// 元の文に戻して、選ぶのをやめる。
    private func stopErasing() {
        guard erasing != nil else { return }
        showErasure(0)
        hadText = hadText && erasing!.sawText
        erasing = nil
    }

    /// 読みから `count` 文字を消した残りと、カーソルより前の分。
    private func remaining(after count: Int) -> (text: String, head: String) {
        let caret = readingCaret ?? reading.count, head = String(reading[..<(caret - count)])
        return (head + String(reading[caret...]), head)
    }

    /// 末尾の `count` 文字を消したように見せる。未確定の間は、変換する前のかなで見せる。
    private func showErasure(_ count: Int) {
        guard let old = erasing, old.removed != count else { return }
        // 空の欄に入れ直した直後は、まだ空だと返ってくることがある
        if expectedText(old).isEmpty { erasing!.sawText = false }
        erasing!.removed = count
        if isComposing {
            takeBack()
            let (text, head) = count == 0 ? (shown, shownToCaret) : remaining(after: count)
            target.setMarked(text, caret: head.utf16.count)
            lastEdit = now()
            return
        }
        if count > old.removed {
            for _ in old.removed..<count { target.deleteBackward() }
        } else {
            target.insert(String(old.text.dropLast(count).suffix(old.removed - count)))
        }
        edited(context: String(old.text.dropLast(count)))
    }

    /// 選んでいる間の、カーソルより前にあるはずの文。
    private func expectedText(_ erasing: Erasing) -> String {
        guard isComposing else { return String(erasing.text.dropLast(erasing.removed)) }
        return base + (erasing.removed == 0 ? shownToCaret : remaining(after: erasing.removed).head)
    }

    /// 選んでいる間に送信されたか、カーソルが動いていたら、取り消す。続けて入れ直すと、送った文が戻ってしまう。
    private func dropErasureIfLost(isNotified: Bool) -> Bool {
        guard let now = erasing else { return false }
        let expected = expectedText(now)
        guard !expected.isEmpty else { return false }
        let before = target.textBefore, hasText = target.hasText
        if hasText { erasing!.sawText = true }
        var isLost = now.sawText && !hasText && (before.isEmpty || isNotified)
        if !isLost, self.now() - lastEdit > Self.settleTime {
            if isComposing {
                let head = now.removed == 0 ? shownToCaret : remaining(after: now.removed).head
                isLost = switch place(of: before, head: head) {
                case .withMarked: false
                case .withoutMarked: includesMarked && readingCaret == nil && !head.isEmpty
                case .elsewhere: wasPresent
                }
            } else {
                // 改行の後ろでは、前の行を返さない欄や、何も返さない欄がある
                func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
                let seen = trim(before), wanted = trim(expected)
                isLost = !seen.isEmpty && !seen.hasSuffix(wanted) && !wanted.hasSuffix(seen)
            }
        }
        guard isLost else { return false }
        erasing = nil
        abandon()
        onUpdate?()
        return true
    }

    public func space() {
        dropIfLost()
        guard isComposing else {
            insertDirectly(" ")
            return
        }
        if readingCaret != nil {
            // 直した読みを変換し直す
            readingCaret = nil
            requestConversion()
            settle(showing: false)
            show(shown)
            return
        }
        settle(showing: false)
        if let clause {
            guard let chosen, clauseOptions.count > 1 else { return }
            pick(clauseOptions[(chosen + 1) % clauseOptions.count], for: clause)
            showClauses()
            return
        }
        guard candidates.count > 1 else {
            show(shown)
            return
        }
        // 「変換」は打った分だけを変換する。まだ打っていない字を含む予測は飛ばし、タップでだけ選ぶ
        let next = ((selected ?? 0) + 1) % candidates.count
        select(next == firstPrediction ? (next + predictions.count) % candidates.count : next)
    }

    /// 文節を直していれば、その文節までを確定し、残りは未確定のまま続ける。
    public func enter() {
        dropIfLost()
        guard isComposing else {
            insertDirectly("\n")
            return
        }
        guard let clause, clause + 1 < clauses.count else {
            commit()
            return
        }
        let head = joined(...clause), rest = clauses[(clause + 1)...].map(\.text).joined()
        let left = Array(reading.dropFirst(clauses[...clause].reduce(0) { $0 + $1.length }))
        let before = context + head
        let nextBefore = !target.isPrivateField && convertsKana ? SurroundingBoost.clipBefore(surroundingBefore + head) : ""
        let nextAfter = !target.isPrivateField && convertsKana ? surroundingAfter : ""
        let kana = learnedReading(through: clause), leftNearby = Array(nearby.suffix(left.count))
        learnClauses(through: clause)
        let id = link(kana, as: head)
        if let id, let memory { links?.resolve(id, phrases: memory.phrases(kana, as: head, clauses: Array(clauses[...clause]))) }
        reset()
        target.insert(head)
        appendFieldCommit(head)
        addToTrail(head, id: id)
        base = before
        context = Self.usable(before)
        surroundingBefore = nextBefore
        surroundingAfter = nextAfter
        reading = left
        nearby = leftNearby
        show(rest)
        requestConversion()
    }

    /// 途中の文節なら次へ進み、最後の文節なら全文を確定する。
    public func choose(_ index: Int) {
        dropIfLost()
        if let clause {
            guard clauseOptions.indices.contains(index) else { return }
            pick(clauseOptions[index], for: clause)
            if clause + 1 < clauses.count {
                focus(clause + 1)
            } else {
                shown = joined(...clause)
                commit()
            }
            return
        }
        guard isComposing else {
            if completions.isEmpty {
                if continuations.indices.contains(index) { insert(continuations[index]) }
                return
            }
            guard completions.indices.contains(index) else { return }
            // 打った分はもう入っているので、続きだけを足す
            target.insert(String(completions[index].dropFirst(word.count)))
            setWord("")
            edited(context: nil)
            return
        }
        guard candidates.indices.contains(index) else { return }
        // 変換を待っている間の候補は、今の読みのものではないので覚えない
        isStaleChoice = isWaiting
        selected = isWaiting ? nil : index
        isWaiting = false
        shown = candidates[index]
        commit()
    }

    /// 帯の `index` 番目の候補が学習から出たものなら、その元。
    public func learned(at index: Int) -> LearnedCandidate? {
        guard choices.indices.contains(index) else { return nil }
        let text = choices[index]
        guard isComposing else { return completions.isEmpty ? LearnedCandidate(text: text, source: .next) : nil }
        // 変換を待っている間の候補は、今の読みのものではない
        guard let memory, !isWaiting else { return nil }
        var found: [ConversionMemory.Entry]
        if let clause {
            let kana = clauseCorrections[text]?.reading ?? reading(of: clause, in: clauses)
            found = memory.known(kana, text)
        } else if predictions.indices.contains(index - firstPrediction) {
            let entry = predictions[index - firstPrediction].entry
            found = memory.known(entry.reading, entry.text)
        } else if let correction = corrections[text] {
            found = memory.known(correction.entry)
        } else {
            let kana = String(reading)
            found = memory.known(kana, text)
            // 文の中の語を、覚えた表記に替えたもの
            let kept = memory.replacing(answer.first ?? "", reading: kana, onlyKana: true)
            let replaced = memory.replacing(kept.text, reading: kana, onlyKana: false)
            let used = text == kept.text ? kept.used : text == replaced.text ? kept.used + replaced.used : []
            found += used.filter { !found.contains($0) }
        }
        return found.isEmpty ? nil : LearnedCandidate(text: text, source: .words(found))
    }

    /// 候補の元になった学習を消し、候補を並べ直す。ふつうの変換でも出る語は、そのまま候補に残る。
    public func forget(_ learned: LearnedCandidate) {
        dropIfLost()
        switch learned.source {
        case .next:
            guard !isComposing, continuations.contains(where: { $0.text == learned.text }) else { return }
            links?.forget(learned.text)
            updateContinuations()
        case .words(let entries):
            memory?.forget(entries)
            guard isComposing, readingCaret == nil, !isWaiting else { break }
            if let clause {
                predictions.removeAll { entries.contains($0.entry) }
                corrections = corrections.filter { !entries.contains($0.value.entry) }
                focus(clause)
            } else {
                let hadAll = hasAll
                selected = nil
                requestId += 1
                accept(answer)
                if hadAll { loadAll() }
            }
        }
        onUpdate?()
    }

    /// 候補の一覧を開いた。読み全体の候補をすべて加える。
    public func loadAll() {
        dropIfLost()
        guard isComposing, clause == nil, readingCaret == nil, !hasAll else { return }
        settle()
        hasAll = true
        let request = ConversionRequest(id: requestId, context: context, reading: String(reading))
        let more = (editor?.allOptions(request, shown: shown) ?? []).filter { !candidates.contains($0) }
        candidates.insert(contentsOf: more, at: converted)
        if let old = selected, old >= converted { selected = old + more.count }
        converted += more.count
        onUpdate?()
    }

    public func commit() {
        stopErasing()
        if loose != nil { dropIfLost() }
        guard isComposing else { return }
        finish(with: "")
    }

    // MARK: - 文節とカーソル

    /// ← → キー。未確定があれば、直している文節の終わりを動かす。なければカーソルを動かす。
    /// 文節に分ける前の ← は、全体を 1 つの文節とみなして末尾から縮める。
    public func moveCursor(by step: Int) {
        dropIfLost()
        guard isComposing else {
            moveCaret(by: step)
            return
        }
        if let caret = readingCaret {
            placeReadingCaret(caret + step)
        } else if let clause {
            resize(clause, by: step)
        } else if openClauses() {
            resize(0, by: step < 0 ? reading.count - 1 - clauses[0].length : step)
            focus(0)
        }
    }

    /// 「変換」を押したまま左右に動かした。未確定があれば直す文節を選ぶ。なければカーソルを動かす。
    public func moveClause(by step: Int) {
        dropIfLost()
        guard isComposing else {
            moveCaret(by: step)
            return
        }
        if let caret = readingCaret {
            placeReadingCaret(caret + step)
        } else if let clause {
            focus(min(clauses.count - 1, max(0, clause + step)))
        } else if openClauses() {
            focus(step < 0 ? clauses.count - 1 : 0)
        }
    }

    /// 未確定を変換前のかなに戻し、途中を直せるようにする。「変換」で変換し直し、「確定」でかなのまま確定する。
    public func editReading() {
        dropIfLost()
        guard isComposing, readingCaret == nil else { return }
        // 待っている変換の結果が、後から表示を変えないようにする
        settle(showing: false)
        leaveClauses()
        selected = nil
        // 読みを見て直すので、打ったときの位置はもう当てにしない
        nearby = Array(repeating: nil, count: reading.count)
        showReading(caret: reading.count)
    }

    /// 「読み」を押したまま左右に動かした。未確定があれば読みの直しに入り、読みの中のカーソルを動かす。なければ入力欄のカーソルを動かす。
    public func moveReadingCaret(by step: Int) {
        dropIfLost()
        guard isComposing else {
            moveCaret(by: step)
            return
        }
        editReading()
        placeReadingCaret((readingCaret ?? reading.count) + step)
    }

    public func placeReadingCaret(_ index: Int) {
        guard isComposing, readingCaret != nil else { return }
        showReading(caret: min(reading.count, max(0, index)))
    }

    /// 読みを直している間に入力欄の未確定をたたくと、iOS は知らせずに表示だけを消す。定期的に入れ直して戻す。
    /// ふだんの変換中は、送信で空になった直後に入れ直すと文字が残るので、行わない。
    public func restoreReading() {
        guard readingCaret != nil, erasing == nil, now() - lastEdit > Self.settleTime else { return }
        target.setMarked(shown, caret: shownToCaret.utf16.count)
    }

    private func showReading(caret: Int) {
        readingCaret = caret
        show(String(reading))
        onUpdate?()
    }

    private func moveCaret(by step: Int) {
        setWord("")
        target.moveCaret(by: step)
        edited(context: nil)
        breakChain()
    }

    private func openClauses() -> Bool {
        settle(showing: false)
        let request = ConversionRequest(id: requestId, context: context, reading: String(reading))
        guard let opened = editor?.openClauses(request, shown: shown), !opened.isEmpty else {
            show(shown)
            return false
        }
        clauses = keepingKana(opened, from: 0)
        // 全体で 1 つなら、前に選んだ表記も含めて、今見せているもののままにする
        if clauses.count == 1 { clauses[0].text = shown }
        selected = nil
        return true
    }

    private func resize(_ index: Int, by delta: Int) {
        guard delta != 0, let next = editor?.resizeClause(index, by: delta), next.count > index else { return }
        // 前の文節で選んだ表記は残す
        clauses = Array(clauses[..<index] + keepingKana(next, from: index)[index...])
        focus(index)
    }

    private func focus(_ index: Int) {
        clause = index
        clauseOptions = editor?.clauseOptions(index) ?? []
        if !clauseOptions.contains(clauses[index].text) { clauseOptions.insert(clauses[index].text, at: 0) }
        let kana = reading(of: index, in: clauses)
        if let known = memory?.text(for: kana), known != clauses[index].text {
            // 次の「変換」で出るように、今の表記のすぐ後ろに置く
            clauseOptions.removeAll { $0 == known }
            clauseOptions.insert(known, at: clauseOptions.firstIndex(of: clauses[index].text)! + 1)
        }
        let registered = dictionary.texts(for: kana).filter { $0 != clauses[index].text }
        clauseOptions.removeAll(where: registered.contains)
        let currentIndex = clauseOptions.firstIndex(of: clauses[index].text)!
        clauseOptions.insert(contentsOf: registered, at: currentIndex + 1)
        if !target.isPrivateField && convertsKana && (!surroundingBefore.isEmpty || !surroundingAfter.isEmpty) {
            let hasKnown = memory?.text(for: kana).map { $0 != clauses[index].text } ?? false
            let anchor = currentIndex + 1 + registered.count + (hasKnown ? 1 : 0)
            let extraSurfaces = (lexicon?.allSurfaces(for: kana) ?? []) + [Kana.katakana(kana)]
            clauseOptions = SurroundingBoost.boostWithExtras(
                clauseOptions, extras: extraSurfaces, insertAt: anchor,
                before: surroundingBefore, after: surroundingAfter
            ).candidates
        }
        clauseCorrections = [:]
        let found = lookup?.corrections(for: kana, converted: clauses[index].text, focused: true) ?? ReadingCorrections()
        // 範囲が読み全体に戻ったら、動かす前に出していた文中の補正も出す。覚えた語での補正は、予測に入っている
        let whole = clauses.count == 1
            ? predictions.filter { $0.reading.count == reading.count } + candidates.compactMap { corrections[$0] } : []
        var seen = Set(clauseOptions)
        let added = (found.likely + found.others + whole).filter { seen.insert($0.text).inserted }
        clauseOptions.insert(contentsOf: added.map(\.text), at: clauseOptions.firstIndex(of: clauses[index].text)! + 1 + registered.count)
        for item in added { clauseCorrections[item.text] = item }
        clauseOptions += extras(kana, clauseOptions).filter { !clauseOptions.contains($0) }
        showClauses()
    }

    private func showClauses() {
        show(clauses.map(\.text).joined())
        onUpdate?()
    }

    private func reading(of index: Int, in clauses: [Clause]) -> String {
        let start = clauses[..<index].reduce(0) { $0 + $1.length }
        return String(reading[start..<start + clauses[index].length])
    }

    private func pick(_ text: String, for index: Int) {
        if text != clauses[index].text { clauses[index].correctedReading = clauseCorrections[text]?.reading }
        clauses[index].plain = clauses[index].plain ?? clauses[index].text
        clauses[index].text = text
    }

    private func keepingKana(_ clauses: [Clause], from start: Int) -> [Clause] {
        guard let memory else { return clauses }
        var clauses = clauses
        for i in start..<clauses.count {
            clauses[i].text = memory.keepingKana(clauses[i].text, reading: reading(of: i, in: clauses))
        }
        return clauses
    }

    private func joined(_ range: PartialRangeThrough<Int>) -> String { clauses[range].map(\.text).joined() }

    private func leaveClauses() {
        guard !clauses.isEmpty else { return }
        clauses = []
        clause = nil
        clauseOptions = []
        clauseCorrections = [:]
        editor?.closeClauses()
    }

    // MARK: - 変換の結果

    /// 古い読みの結果は捨てる。
    public func receive(_ results: [String], for id: Int) {
        guard id == requestId, isWaiting, isComposing, !dropIfLost(), erasing == nil else { return }
        accept(results)
    }

    /// 変換の準備ができた。それまでに打った分を変換し直す。
    public func converterReady() {
        guard isComposing, selected == nil, clause == nil, readingCaret == nil else { return }
        if erasing == nil { requestConversion() } else { isWaiting = true }
    }

    // MARK: - 入力欄の変化

    /// 送信や別の場所へのタップで、入力欄から未確定が消えていたら忘れる。キーを押したときと、未確定の間は定期的に呼ぶ。
    /// 文字があった欄が空になったら、通知がなくても待たずに忘れる。
    /// 文脈が古くても、欄が変わったという通知と文字の消失がそろえば待たない。
    @discardableResult
    public func dropIfLost(isNotified: Bool = false) -> Bool {
        if erasing != nil { return dropErasureIfLost(isNotified: isNotified) }
        guard isComposing else {
            if !target.hasText {
                fieldHistory = ""
            } else if !target.isPrivateField && convertsKana {
                observeFieldContext(target.textBefore)
            }
            checkTrail(isNotified: isNotified)
            return false
        }
        if loose != nil { return dropIfMoved(isNotified: isNotified) }
        let before = target.textBefore, hasText = target.hasText
        let place = place(of: before)
        // 打ってすぐ送信されても気づけるように、あったかどうかは待たずに覚える
        if hasText { hadText = true }
        if place == .withMarked { (includesMarked, wasPresent) = (true, true) }
        let isGone = hadText && !hasText
        guard now() - lastEdit > Self.settleTime || isGone && (before.isEmpty || isNotified) else { return false }

        let isLost = switch place {
        case .withMarked: false
        // カーソルを読みの先頭に置くと、未確定を含む欄でも文脈は打ち始めと同じになる
        case .withoutMarked where readingCaret == 0: isGone
        // 未確定を含まない欄では、文脈だけでは消えたかどうか分からない
        case .withoutMarked: includesMarked || isGone
        case .elsewhere: wasPresent || isGone
        }
        if isLost {
            abandon()
            return true
        }
        if place == .elsewhere {
            // 打ち始めの文脈が古かった。今の文脈から始め直す
            includesMarked = !shownToCaret.isEmpty && before.hasSuffix(shownToCaret)
            base = includesMarked ? String(before.dropLast(shownToCaret.count)) : before
        }
        wasPresent = true
        return false
    }

    /// 手が止まったら、未確定の印を外して普通の文字にする。定期的に呼ぶ。
    ///
    /// iOS 27 は、未確定をたたくと知らせずに表示だけを消す。普通の文字なら消えず、カーソルの動きも知らせてくる。
    /// iOS が下線を付けるのは印のある文字だけなので、下線も消える。続きを打つと、消して未確定に戻す。読みや文節を直している間は、カーソルを途中に置くので外さない。
    public func releaseMark() {
        guard isComposing, erasing == nil, loose == nil, !cannotRelease, readingCaret == nil, clause == nil,
              now() - lastEdit > Self.releaseTime,
              // 1 回の削除で 1 文字ずつ確実に消せるものだけ
              shown.allSatisfy({ $0.unicodeScalars.count == 1 }) else { return }
        // 印を外しただけだと、アプリが欄を空にしても文字が残る (送信したあとなど)。空白を付けて確定し、別の瞬間に空白を消すと残らない。
        // 分けて頼むと、iOS は順番を入れ替えて空白を前に入れることがあり、その間に送信されると文字が残る。必ず 1 回で入れる。
        // 欄が空になるのとほぼ同時だと、この書き込みが文字を戻してしまう。1 回にすると減るが、なくならない。
        // もうたたかれて表示が消えていても、これで戻る。
        // 直前の setMarked をアプリがまだ処理していないと、iOS は確定を先に行い、あとから未確定を入れ直して文字が重なる。
        // 先に空の未確定を送っておくと、順番が入れ替わっても最後に未確定が消え、同じ結果になる。
        target.setMarked("", caret: 0)
        target.insert(shown + " ")
        loose = shown
        (isCleaning, hasPad) = (true, true)
        lastEdit = now()
        looseEdit = lastEdit
        let id = requestId, context = target.textBefore
        after(Self.cleanTime) { [weak self] in
            guard let self, isCleaning, requestId == id, !dropIfLost() else { return }
            // カーソルが動いていたら、別の文字を消してしまう。文脈はまだ届いていないこともある
            let before = target.textBefore
            guard before == context || before.hasSuffix(" ") else {
                hasPad = false
                abandon()
                return
            }
            removePad()
            isCleaning = false
            lastEdit = now()
            looseEdit = lastEdit
        }
    }

    /// キーの操作と変換の結果は、これを通す。ふだんはすぐ行う。
    ///
    /// 印を外す書き込みから約 0.01 秒以内に次を書くと、iOS 27 は消したはずの文字を戻し、「店 田中」のように残ることがある。
    /// そのとき `textBefore` は正しいままなので、あとからは気づけない。間を空けてから、打った順に行う。
    public func whenQuiet(_ work: @escaping @MainActor () -> Void) {
        let left = loose == nil ? 0 : looseEdit + Self.quietTime - now()
        guard left > 0 || !held.isEmpty else {
            work()
            return
        }
        held.append(work)
        guard held.count == 1 else { return }
        after(left) { [weak self] in
            guard let self else { return }
            let works = held
            held = []
            for work in works { work() }
        }
    }

    /// 印を外したあと、この時間のうちに欄が空になったら、送信と重なったとみなす。
    private static let undoTime: TimeInterval = 0.1
    /// 戻った文字を消すまで待つ時間。欄を移ったときや、アプリが別の文を入れたときは、この間に文脈が届く。
    private static let undoDelay: TimeInterval = 0.28

    private func removePad() {
        if hasPad { target.deleteBackward() }
        hasPad = false
    }

    /// 置いた文字からカーソルが動いていたら、そのまま確定したとみなす。
    private func dropIfMoved(isNotified: Bool = false) -> Bool {
        // 印を外す書き込みと、送信で欄が空になるのが重なると、送った文字が欄に戻る。
        // 直後に前後とも空になったと知らせが来たら、戻った分を消す。別の場所をたたいたときは前後に文が残るので、消さない。
        // 文のある別の欄へ移ったときも、初めは空だと知らせが来る。すぐ消すとその欄の文を消すので、待って確かめ直す。
        // 戻った文字は、待っても文脈に現れない。
        if isNotified, now() - lastEdit < Self.undoTime, target.textBefore.isEmpty, target.textAfter.isEmpty {
            let count = (loose?.count ?? 0) + (hasPad ? 1 : 0)
            hasPad = false
            abandon()
            let id = requestId, edit = lastEdit
            after(Self.undoDelay) { [weak self] in
                guard let self, requestId == id, lastEdit == edit, !isComposing,
                      target.textBefore.isEmpty, target.textAfter.isEmpty else { return }
                for _ in 0..<count { target.deleteBackward() }
            }
            return true
        }
        if isCleaning {
            // 空白の分だけ文脈が変わるので、空になったかどうかだけを見る
            guard !target.hasText else { return false }
            hasPad = false
            abandon()
            return true
        }
        let before = target.textBefore
        if let looseContext {
            if before == looseContext { return false }
        } else if let loose, before.hasSuffix(loose) {
            looseContext = before
            return false
        } else if target.hasText, now() - lastEdit <= Self.settleTime {
            // 空なら送信されたので待たない。待つ間に次の字を打つと、送った文が戻る
            return false
        } else {
            // 空になっただけなら、送信された
            cannotRelease = target.hasText
        }
        abandon()
        return true
    }

    /// 置いた文字を消す。同じ処理の中で続けて入れても、iOS は順番どおりに扱う。
    private func takeBack() {
        removePad()
        for _ in loose ?? "" { target.deleteBackward() }
        loose = nil
        looseContext = nil
        isCleaning = false
    }

    private enum Place { case withMarked, withoutMarked, elsewhere }

    /// 文脈は文の途中で切れることがあるので、短いほうが長いほうの末尾にあれば同じ場所とみなす。
    private func place(of before: String, head: String? = nil) -> Place {
        func isSame(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && (a.hasSuffix(b) || b.hasSuffix(a)) }
        if before == base { return .withoutMarked }
        if isSame(before, base + (head ?? shownToCaret)) { return .withMarked }
        // カーソルを動かしても、前の位置までの文脈を返し続ける欄がある
        if readingCaret != nil, (1...reading.count).contains(where: { before == base + String(reading.prefix($0)) }) { return .withMarked }
        return isSame(before, base) ? .withoutMarked : .elsewhere
    }

    /// 未確定を、今のまま入力欄に残して終わらせる。欄を離れるときに使う。
    /// WebKit は消えた未確定を覚え続け、以後の入力を無視するので、必ず unmark する。
    public func abandon() {
        stopErasing()
        committedContext = nil
        setWord("")
        guard isComposing else {
            breakChain()
            return
        }
        // 確定せずに送信した文も、直前の確定とのつながりは覚える
        learn()
        breakChain()
        let wasLoose = loose != nil
        removePad()
        reset()
        // 送信で空になったときは、欄に未確定が残っているかもしれないので、必ず終わらせる
        if !wasLoose || !target.hasText { target.unmark() }
        onUpdate?()
    }

    /// 入力欄に入った。前の欄の未確定も、欄に残っているかもしれない未確定も持ち込まない。
    public func enterField() {
        erasing = nil
        if isComposing { abandon() } else { target.unmark() }
        breakChain()
        setWord("")
        committedContext = nil
        fieldHistory = ""
        cannotRelease = false
    }

    // MARK: - 前に選んだ表記

    /// 自分で選んだ表記を覚える。選ばずに確定した変換は、文脈で変わるので、予測のためにだけ覚える。
    /// つながりを覚えたら、その番号を返す。読みと表記の組が決まらないものは、つながりを切る。
    @discardableResult
    private func learn() -> Int? {
        guard let memory, !isStaleChoice else {
            breakChain()
            return nil
        }
        memory.useDomains(in: String(reading), as: shown, context: context)
        if !clauses.isEmpty {
            let kana = learnedReading(through: clauses.count - 1)
            let text = clauses.map(\.text).joined()
            if text != plain { memory.learn(kana, as: text, insteadOf: plain, isSentence: clauses.count > 1) }
            memory.use(kana, as: text, clauses: clauses)
            learnClauses(through: clauses.count - 1)
            let id = link(kana, as: text)
            if let id { links?.resolve(id, phrases: memory.phrases(kana, as: text, clauses: clauses)) }
            return id
        }
        let kana = String(reading)
        guard let selected else {
            // 読みを直してかなのまま確定した語も、使った語に数える
            if readingCaret != nil { return use(kana, as: kana) }
            if !isWaiting, let first = candidates.first, first == shown { return use(kana, as: first) }
            breakChain()
            return nil
        }
        if predictions.indices.contains(selected - firstPrediction) {
            let prediction = predictions[selected - firstPrediction]
            memory.use(prediction.entry)
            return use(prediction.reading, as: prediction.text, isRemembered: false)
        }
        let text = candidates[selected]
        if let correction = corrections[text] {
            memory.use(correction.entry)
            return use(correction.reading, as: text, isRemembered: false)
        }
        // 英単語補完から選んだ語は、その英単語自体を予測のために覚える (途中読みの先頭候補は変えない)
        if selected >= converted,
           kana.allSatisfy({ $0.isASCII && $0.isLetter }),
           text.allSatisfy({ $0.isASCII && $0.isLetter }),
           text.lowercased().hasPrefix(kana.lowercased()) {
            return use(text, as: text)
        }
        // 英訳や絵文字などの添えものは、次も先頭に出ると邪魔になる
        guard selected < converted || text == kana || text == Kana.katakana(kana) else { return use(kana, as: text, isRemembered: false) }
        if selected > 0 || memory.text(for: kana) == text { memory.learn(kana, as: text, insteadOf: plain) }
        return use(kana, as: text)
    }

    /// 文節に分けて、予測とつながりのために覚える。`isRemembered` が false なら、つながりだけを覚える。
    @discardableResult
    private func use(_ kana: String, as text: String, isRemembered: Bool = true) -> Int? {
        guard let memory else { return nil }
        let id = link(kana, as: text), isShort = kana.count <= ConversionMemory.maxReading
        let finish: @MainActor @Sendable ([Clause]) -> Void = { [weak self, links] clauses in
            // 長いものは、文節のつながりだけを覚える
            if isRemembered { memory.use(kana, as: text, clauses: isShort ? clauses : []) }
            guard let id, let links else { return }
            links.resolve(id, phrases: memory.phrases(kana, as: text, clauses: clauses))
            self?.phrasesArrived()
        }
        if let editor, id != nil || isRemembered && isShort {
            editor.splitClauses(ConversionRequest(id: requestId, context: context, reading: kana), shown: text, completion: finish)
        } else {
            finish([])
        }
        return id
    }

    private func learnedReading(through last: Int) -> String {
        (0...last).map { clauses[$0].correctedReading ?? reading(of: $0, in: clauses) }.joined()
    }

    private func learnClauses(through last: Int) {
        for index in 0...last {
            let kana = clauses[index].correctedReading ?? reading(of: index, in: clauses), text = clauses[index].text
            if let plain = clauses[index].plain, plain != text {
                memory?.learn(kana, as: text, insteadOf: plain, isSentence: false)
            } else {
                memory?.use(kana, as: text, clauses: [Clause(length: kana.count, text: text)])
            }
        }
    }

    // MARK: - 続きの予測

    /// 続けて入力した文字。
    private struct Piece {
        var text: String
        /// つながりの番号。句読点や改行だけなら nil。
        let id: Int?
        /// ⌫ で一部を消した。残りは、覚えたものとは別の文字になっている。
        var isPartial = false
    }

    /// これより前に確定した分は、⌫ で戻っても続きを出さない。
    private static let trailLimit = 40

    private func link(_ kana: String, as text: String) -> Int? {
        // 消し残しの後ろに打ったものは、前の確定の続きとはいえない
        if trail.contains(where: \.isPartial) { breakChain() }
        return predictsNext ? links?.commit(kana, as: text) : nil
    }

    private func addToTrail(_ text: String, id: Int?) {
        guard links != nil, predictsNext, !text.isEmpty else { return }
        trail.append(Piece(text: text, id: id))
        if trail.count > Self.trailLimit { trail.removeFirst() }
        trailContext = nil
        updateContinuations()
    }

    /// 未確定にせずに入れた文字。句読点、空白、改行のほかは、つながりを切る。
    private func extendTrail(with text: String) {
        guard !trail.isEmpty, !text.isEmpty else { return }
        if text.allSatisfy({ ConversionMemory.marks.contains($0) || $0.isWhitespace }) { addToTrail(text, id: nil) } else { breakChain() }
    }

    /// ⌫ で 1 字消した。確定した文字に手が付いたら、覚えたつながりを取り消す。すべて消えたら、その前の確定の続きを出す。
    private func shrinkTrail() {
        guard var last = trail.popLast() else { return }
        last.text.removeLast()
        if let id = last.id, !last.isPartial {
            guard links?.undo(id) == true else {
                breakChain()
                return
            }
            last.isPartial = true
        }
        if !last.text.isEmpty { trail.append(last) }
        trailContext = nil
        if trail.isEmpty { breakChain() } else { updateContinuations() }
    }

    private func breakChain() {
        links?.breakChain()
        trail = []
        trailContext = nil
        continuations = []
    }

    private func updateContinuations() {
        continuations = trail.isEmpty || trail.contains(where: \.isPartial) ? [] : links?.continuations ?? []
    }

    /// 直前の確定を文節に分け終えた。
    private func phrasesArrived() {
        let old = continuations
        updateContinuations()
        if !isComposing, continuations != old { onUpdate?() }
    }

    /// 未確定がない間に、送信で欄が空になったか、カーソルが動いていたら、つながりを切る。
    private func checkTrail(isNotified: Bool) {
        guard !trail.isEmpty else { return }
        let isSettled = now() - lastEdit > Self.settleTime
        if !target.hasText {
            // 知らせは自分の編集では来ないので、空なら待たない
            if isSettled || isNotified { loseTrail() }
            return
        }
        guard isSettled else { return }
        let before = target.textBefore
        if let trailContext {
            if before != trailContext { loseTrail() }
            return
        }
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let seen = trim(before), wanted = trim(trail.map(\.text).joined())
        // 改行の後ろでは、前の行を返さない欄がある。何も返さない欄もある。どちらも、動いたとは決められない
        if seen.isEmpty { return }
        if seen.hasSuffix(wanted) || wanted.hasSuffix(seen) { trailContext = before } else { loseTrail() }
    }

    private func loseTrail() {
        let wasShown = !continuations.isEmpty
        breakChain()
        if wasShown { onUpdate?() }
    }

    /// 出した続きを選んだ。
    private func insert(_ next: Phrase) {
        let before = currentText()
        // 文節に分けるときの手がかり
        context = Self.usable(before)
        target.insert(next.text)
        edited(context: before + next.text)
        addToTrail(next.text, id: use(next.reading, as: next.text))
        onUpdate?()
    }

    /// 前に選んだ表記を、変換の結果の先頭に加える。
    private func recalling(_ results: [String], _ kana: String) -> [String] {
        plain = results.first ?? ""
        guard let memory else { return results }
        plain = memory.keepingKana(plain, reading: kana)
        return [memory.text(for: kana) ?? "", plain, memory.replacingWords(plain, reading: kana)] + results
    }

    // MARK: - 内部

    /// 英訳、国名、絵文字、顔文字。
    private func extras(_ kana: String, _ surfaces: [String]) -> [String] {
        (lookup?.extras(reading: kana, surfaces: surfaces.prefix(3) + [kana, Kana.katakana(kana)]) ?? [])
            + (lookup?.kaomoji(kana) ?? [])
    }

    private func setWord(_ text: String) {
        guard text != word else { return }
        word = text
        completions = lookup?.completions(of: text) ?? []
    }

    private func extendWord(with text: String) {
        func isLetter(_ c: Character) -> Bool { c.isASCII && c.isLetter }
        guard text.count == 1, isLetter(text.first!) else {
            setWord("")
            return
        }
        // 語の途中から打ち始めたら、前にある分も合わせる
        let start = word.isEmpty && now() - lastEdit > Self.settleTime
            ? String(target.textBefore.suffix(24).reversed().prefix(while: isLetter).reversed()) : word
        setWord(start + text)
    }

    private func currentText() -> String {
        committedContext.flatMap { now() - lastEdit <= Self.settleTime ? $0 : nil } ?? target.textBefore
    }

    private static func usable(_ text: String) -> String {
        // 前の行は別の話題のことが多い
        String((text.split(separator: "\n", omittingEmptySubsequences: false).last ?? "").suffix(contextLength))
    }

    private func edited(context: String?) {
        lastEdit = now()
        committedContext = context
    }

    private func observeFieldContext(_ text: String) {
        guard !target.isPrivateField && convertsKana else {
            fieldHistory = ""
            return
        }
        guard !text.isEmpty else { return }
        if fieldHistory.isEmpty || text.hasPrefix(fieldHistory) {
            fieldHistory = SurroundingBoost.clipBefore(text)
        } else if fieldHistory.hasSuffix(text) {
            return
        } else {
            let sep = fieldHistory.hasSuffix("\n") || text.hasPrefix("\n") ? "" : "\n"
            fieldHistory = SurroundingBoost.clipBefore(fieldHistory + sep + text)
        }
    }

    private func appendFieldCommit(_ text: String) {
        guard !target.isPrivateField && convertsKana else {
            fieldHistory = ""
            return
        }
        guard !text.isEmpty else { return }
        fieldHistory = SurroundingBoost.clipBefore(fieldHistory + text)
    }

    private func show(_ text: String) {
        shown = text
        takeBack()
        target.setMarked(text, caret: shownToCaret.utf16.count)
        lastEdit = now()
        // 1 文字で送信すると、次に欄を確認するまでにもう空になっていることがある。
        if !hadText { hadText = target.hasText }
    }

    private func select(_ index: Int) {
        selected = index
        show(candidates[index])
        onUpdate?()
    }

    private func requestConversion() {
        requestId += 1
        isWaiting = true
        onUpdate?()
        converter.start(ConversionRequest(id: requestId, context: context, reading: String(reading)))
    }

    /// 読みの最後が変わった。同じ処理の中で消して入れ直すと消した字が残るので、変換後の文字を 1 回で反映する。
    private func replaceReading() {
        requestConversion()
        settle()
    }

    /// 変換の結果を待つ。続けて入力欄を書き換えるなら、showing を false にして 1 回にまとめる。
    public func settle(showing: Bool = true) {
        guard isWaiting else { return }
        accept(converter.wait(ConversionRequest(id: requestId, context: context, reading: String(reading))) ?? [], showing: showing)
    }

    private func accept(_ results: [String], showing: Bool = true) {
        isWaiting = false
        answer = results
        let kana = String(reading)
        var seen = Set<String>()
        hasAll = false
        let options = Kana.monthOptions(kana) + results
        // アドレスは、エンジンが使えないときも候補を出す
        let literal = kana.allSatisfy(Kana.isASCIIAlphanumeric) || MailDomain.isPlainAddress(kana) ? [kana] : []
        var recalled = recalling(Kana.keepingLiterals(kana, in: literal + options), kana).filter { !$0.isEmpty }
        // 短い読みで登録した長い語が勝手に入らないよう、選んで覚えるまでは 2 番目に置く
        let registered = dictionary.texts(for: kana)
        if !registered.isEmpty { recalled = [recalled.first ?? kana] + registered + recalled.dropFirst() }
        var results = recalled.filter { seen.insert($0).inserted }
        firstPrediction = 1 + registered.filter { $0 != results[0] }.count
        if !target.isPrivateField && convertsKana && (!surroundingBefore.isEmpty || !surroundingAfter.isEmpty) {
            let extraSurfaces = (lexicon?.allSurfaces(for: kana) ?? []) + [Kana.katakana(kana)]
            let boosted = SurroundingBoost.boostWithExtras(
                results, extras: extraSurfaces, insertAt: firstPrediction,
                before: surroundingBefore, after: surroundingAfter
            )
            results = boosted.candidates
            for item in results { seen.insert(item) }
            firstPrediction += boosted.promotedCount
        }
        converted = results.count
        let first = results + [kana, Kana.katakana(kana)].filter { seen.insert($0).inserted }
        // 名指しで探している漢字と顔文字は、最初の変換のすぐ後ろに置く
        let asked = (lookup?.kanji(byRadicals: kana) ?? []) + (kana == "かおもじ" ? lookup?.kaomoji(kana) ?? [] : [])
        let found = asked.filter { seen.insert($0).inserted }
        let english = kana.allSatisfy { $0.isASCII && $0.isLetter } ? lookup?.completions(of: kana) ?? [] : []
        candidates = first + (english + extras(kana, results)).filter { seen.insert($0).inserted }
        candidates.insert(contentsOf: found, at: firstPrediction)
        if !results.isEmpty { converted += found.count }
        let wholeLearned = results.isEmpty ? [] : (memory?.wholeCorrections(for: kana) ?? [])
        let wholeLearnedTexts = Set(wholeLearned.map(\.text))
        predictions = results.isEmpty ? [] : (dictionary.predictions(for: kana, converted: results[0])
            + (memory?.predictions(for: kana, converted: results[0], context: context) ?? []))
            .filter { !wholeLearnedTexts.contains($0.text) && seen.insert($0.text).inserted }
        candidates.insert(contentsOf: predictions.map(\.text), at: firstPrediction)
        converted += predictions.count
        corrections = [:]
        if !results.isEmpty {
            let found = ReadingCorrections.forConversion(
                lookup: lookup, lexicon: lexicon, memory: memory, typed: kana, converted: results[0])
            func add(_ items: [ConversionMemory.Prediction], at index: Int) {
                let new = items.filter { seen.insert($0.text).inserted }
                candidates.insert(contentsOf: new.map(\.text), at: index)
                converted += new.count
                for item in new { corrections[item.text] = item }
            }
            add(found.likely, at: firstPrediction + predictions.count)
            add(found.others, at: converted)
        }
        if showing, shown != candidates[0] { show(candidates[0]) } else { shown = candidates[0] }
        onUpdate?()
        if showing, let result = results.first { requestClauseCorrections(kana, converted: result) }
    }

    private func requestClauseCorrections(_ kana: String, converted text: String) {
        guard let editor else { return }
        let matches = (memory?.clauseCorrectionMatches(kana) ?? []) + (lookup?.clauseCorrectionMatches(kana) ?? [])
        guard !matches.isEmpty else { return }
        let request = ConversionRequest(id: requestId, context: context, reading: kana)
        editor.splitClauses(request, shown: text) { [weak self] clauses in
            guard let self, request.id == self.requestId, self.isComposing,
                  self.selected == nil, self.clause == nil, self.readingCaret == nil,
                  self.candidates.first == text, !self.dropIfLost() else { return }
            let found = ReadingCorrections.inClauses(matches, reading: kana, converted: text, clauses: clauses)
                .filter { !self.candidates.contains($0.text) }
            guard !found.isEmpty else { return }
            self.candidates.insert(contentsOf: found.map(\.text), at: self.firstPrediction + self.predictions.count)
            self.converted += found.count
            for item in found { self.corrections[item.text] = item }
            self.onUpdate?()
        }
    }

    /// 確定は insert の 1 回だけで行う。直前に setMarked を呼ぶと、iOS では順番が入れ替わり、
    /// 確定した語の後ろに同じ語が未確定で残ることがある。
    private func finish(with suffix: String) {
        settle(showing: false)
        let id = learn(), body = shown
        let text = body + suffix, before = context + text
        // 同じ文字でも入れ直す。そのままだと、下線の表示が残る
        takeBack()
        reset()
        target.insert(text)
        appendFieldCommit(text)
        edited(context: before)
        if id != nil {
            addToTrail(body, id: id)
            extendTrail(with: suffix)
        }
        onUpdate?()
    }

    private func reset() {
        leaveClauses()
        readingCaret = nil
        reading = []
        nearby = []
        candidates = []
        answer = []
        converted = 0
        predictions = []
        corrections = [:]
        firstPrediction = 1
        isStaleChoice = false
        plain = ""
        hasAll = false
        selected = nil
        shown = ""
        isWaiting = false
        (wasPresent, includesMarked, hadText) = (false, false, false)
        (loose, looseContext) = (nil, nil)
        (isCleaning, hasPad) = (false, false)
        surroundingBefore = ""
        surroundingAfter = ""
        requestId += 1
    }
}
