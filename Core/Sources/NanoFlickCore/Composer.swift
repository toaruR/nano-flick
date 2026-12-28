// SPDX-License-Identifier: MIT

import Foundation

/// 入力欄。iOS では UITextDocumentProxy。
@MainActor
public protocol TextTarget: AnyObject {
    /// カーソルより前の文。未確定を含む入力欄と、含まない入力欄がある (iOS 27 の標準の入力欄は含まない)。
    var textBefore: String { get }
    /// 未確定も含めて、入力欄に文字がある。
    var hasText: Bool { get }
    /// 未確定の文字を置き換え、カーソルをその中の `caret` (UTF-16) に置く。
    func setMarked(_ text: String, caret: Int)
    /// 未確定があれば置き換えて確定し、なければそのまま入れる。
    func insert(_ text: String)
    func deleteBackward()
    func moveCaret(by offset: Int)
    /// 未確定の文字を、今のまま入力欄に残して終わらせる。
    func unmark()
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

    public private(set) var reading: [Character] = []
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
    public var onUpdate: (() -> Void)?
    public var isComposing: Bool { !reading.isEmpty }

    /// 候補の帯に出すもの。文節を直している間は、その文節の候補。
    public var choices: [String] { !isComposing ? completions : clause == nil ? candidates : clauseOptions }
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
    private var shownToCaret: String { clause.map { joined(...$0) } ?? shown }

    private unowned let target: TextTarget
    private let converter: Converter
    private let editor: ClauseEditing?
    private let lookup: LookupDictionary?
    /// 候補のうち、変換エンジンが返した数。
    private var converted = 0
    private var hasAll = false
    /// 直接打っている英単語と、その続きの候補。
    private var word = ""
    private var completions: [String] = []
    private let now: () -> Double
    private var context = ""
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

    public init(target: TextTarget, converter: Converter, editor: ClauseEditing? = nil, lookup: LookupDictionary? = nil,
                now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.target = target
        self.converter = converter
        self.editor = editor
        self.lookup = lookup
        self.now = now
    }

    // MARK: - キー

    public func type(_ c: Character) {
        dropIfLost()
        if selected != nil || clause != nil || reading.count >= Self.maxReading { commit() }
        if !isComposing {
            // 記号だけを変換しても意味がないので、文の途中でなければそのまま入れる
            guard Kana.isKana(c) else {
                insertDirectly(String(c))
                return
            }
            base = currentText()
            context = Self.usable(base)
        }
        setWord("")
        reading.append(c)
        show(shown + String(c))
        requestConversion()
    }

    /// 英字や数字など。未確定があれば確定して、その後ろに入れる。
    public func insertDirectly(_ text: String) {
        dropIfLost()
        guard isComposing else {
            extendWord(with: text)
            target.insert(text)
            edited(context: nil)
            return
        }
        // 確定と文字を別々に入れると、iOS では順番が入れ替わることがある
        finish(with: text)
        extendWord(with: text)
    }

    public func modifyLast() {
        dropIfLost()
        guard isComposing else {
            guard let last = target.textBefore.last, let next = Kana.next(after: last) else { return }
            target.deleteBackward()
            target.insert(String(next))
            edited(context: nil)
            return
        }
        guard selected == nil, clause == nil, let next = Kana.next(after: reading.last!) else { return }
        reading[reading.count - 1] = next
        replaceReading()
    }

    public func delete() {
        dropIfLost()
        guard isComposing else {
            setWord(String(word.dropLast()))
            target.deleteBackward()
            edited(context: nil)
            return
        }
        if selected != nil || clause != nil {
            // 候補選びや文節の直しをやめて、最初の変換に戻す
            selected = nil
            leaveClauses()
            show(candidates[0])
            onUpdate?()
            return
        }
        reading.removeLast()
        guard isComposing else {
            let before = context
            reset()
            target.setMarked("", caret: 0)
            edited(context: before)
            onUpdate?()
            return
        }
        replaceReading()
    }

    public func space() {
        dropIfLost()
        guard isComposing else {
            insertDirectly(" ")
            return
        }
        settle(showing: false)
        if let clause {
            guard let chosen, clauseOptions.count > 1 else { return }
            clauses[clause].text = clauseOptions[(chosen + 1) % clauseOptions.count]
            showClauses()
            return
        }
        guard candidates.count > 1 else {
            show(shown)
            return
        }
        select(((selected ?? 0) + 1) % candidates.count)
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
        reset()
        target.insert(head)
        base = before
        context = Self.usable(before)
        reading = left
        show(rest)
        requestConversion()
    }

    /// 候補を押した。選んで確定する。文節を直している間は、その文節だけを替えて次の文節へ進む。
    public func choose(_ index: Int) {
        dropIfLost()
        if let clause {
            guard clauseOptions.indices.contains(index) else { return }
            clauses[clause].text = clauseOptions[index]
            if clause + 1 < clauses.count { focus(clause + 1) } else { showClauses() }
            return
        }
        guard isComposing else {
            guard completions.indices.contains(index) else { return }
            // 打った分はもう入っているので、続きだけを足す
            target.insert(String(completions[index].dropFirst(word.count)))
            setWord("")
            edited(context: nil)
            return
        }
        guard candidates.indices.contains(index) else { return }
        isWaiting = false
        shown = candidates[index]
        commit()
    }

    /// 候補の一覧を開いた。読み全体の候補をすべて加える。
    public func loadAll() {
        guard isComposing, clause == nil, !hasAll else { return }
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
        if let clause {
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
        if let clause {
            focus(min(clauses.count - 1, max(0, clause + step)))
        } else if openClauses() {
            focus(step < 0 ? clauses.count - 1 : 0)
        }
    }

    private func moveCaret(by step: Int) {
        setWord("")
        target.moveCaret(by: step)
        edited(context: nil)
    }

    private func openClauses() -> Bool {
        settle(showing: false)
        let request = ConversionRequest(id: requestId, context: context, reading: String(reading))
        guard let opened = editor?.openClauses(request, shown: shown), !opened.isEmpty else {
            show(shown)
            return false
        }
        clauses = opened
        selected = nil
        return true
    }

    private func resize(_ index: Int, by delta: Int) {
        guard delta != 0, let next = editor?.resizeClause(index, by: delta), next.count > index else { return }
        // 前の文節で選んだ表記は残す
        clauses = Array(clauses[..<index] + next[index...])
        focus(index)
    }

    private func focus(_ index: Int) {
        clause = index
        clauseOptions = editor?.clauseOptions(index) ?? []
        if !clauseOptions.contains(clauses[index].text) { clauseOptions.insert(clauses[index].text, at: 0) }
        let start = clauses[..<index].reduce(0) { $0 + $1.length }
        let kana = String(reading[start..<start + clauses[index].length])
        clauseOptions += extras(kana, clauseOptions).filter { !clauseOptions.contains($0) }
        showClauses()
    }

    private func showClauses() {
        show(clauses.map(\.text).joined())
        onUpdate?()
    }

    private func joined(_ range: PartialRangeThrough<Int>) -> String { clauses[range].map(\.text).joined() }

    private func leaveClauses() {
        guard !clauses.isEmpty else { return }
        clauses = []
        clause = nil
        clauseOptions = []
        editor?.closeClauses()
    }

    // MARK: - 変換の結果

    /// 古い読みの結果は捨てる。
    public func receive(_ results: [String], for id: Int) {
        guard id == requestId, isWaiting, isComposing else { return }
        accept(results)
    }

    /// 変換の準備ができた。それまでに打った分を変換し直す。
    public func converterReady() {
        if isComposing, selected == nil, clause == nil { requestConversion() }
    }

    // MARK: - 入力欄の変化

    /// 送信や別の場所へのタップで、入力欄から未確定が消えていたら忘れる。キーを押したときと、未確定の間は定期的に呼ぶ。
    @discardableResult
    public func dropIfLost() -> Bool {
        guard isComposing else { return false }
        let before = target.textBefore, hasText = target.hasText
        let place = place(of: before)
        // 打ってすぐ送信されても気づけるように、あったかどうかは待たずに覚える
        if hasText { hadText = true }
        if place == .withMarked { (includesMarked, wasPresent) = (true, true) }
        guard now() - lastEdit > Self.settleTime else { return false }

        let isLost = switch place {
        case .withMarked: false
        // 未確定を含まない欄では、文脈だけでは消えたかどうか分からない
        case .withoutMarked: includesMarked || (hadText && !hasText)
        case .elsewhere: wasPresent || (hadText && !hasText)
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

    private enum Place { case withMarked, withoutMarked, elsewhere }

    /// 文脈は文の途中で切れることがあるので、短いほうが長いほうの末尾にあれば同じ場所とみなす。
    private func place(of before: String) -> Place {
        func isSame(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && (a.hasSuffix(b) || b.hasSuffix(a)) }
        if before == base { return .withoutMarked }
        if isSame(before, base + shownToCaret) { return .withMarked }
        return isSame(before, base) ? .withoutMarked : .elsewhere
    }

    /// 未確定を、今のまま入力欄に残して終わらせる。欄を離れるときに使う。
    /// WebKit は消えた未確定を覚え続け、以後の入力を無視するので、必ず unmark する。
    public func abandon() {
        committedContext = nil
        setWord("")
        guard isComposing else { return }
        reset()
        target.unmark()
        onUpdate?()
    }

    /// 入力欄に入った。前の欄の未確定も、欄に残っているかもしれない未確定も持ち込まない。
    public func enterField() {
        if isComposing { abandon() } else { target.unmark() }
        setWord("")
        committedContext = nil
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

    private func show(_ text: String) {
        shown = text
        target.setMarked(text, caret: shownToCaret.utf16.count)
        lastEdit = now()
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
        let kana = String(reading)
        var seen = Set<String>()
        hasAll = false
        let results = results.filter { !$0.isEmpty && seen.insert($0).inserted }
        converted = results.count
        let first = results + [kana, Kana.katakana(kana)].filter { seen.insert($0).inserted }
        // 名指しで探している漢字と顔文字は、最初の変換のすぐ後ろに置く
        let asked = (lookup?.kanji(byRadicals: kana) ?? []) + (kana == "かおもじ" ? lookup?.kaomoji(kana) ?? [] : [])
        let found = asked.filter { seen.insert($0).inserted }
        candidates = first + extras(kana, results).filter { seen.insert($0).inserted }
        candidates.insert(contentsOf: found, at: 1)
        if !results.isEmpty { converted += found.count }
        if showing, shown != candidates[0] { show(candidates[0]) } else { shown = candidates[0] }
        onUpdate?()
    }

    /// 確定は insert の 1 回だけで行う。直前に setMarked を呼ぶと、iOS では順番が入れ替わり、
    /// 確定した語の後ろに同じ語が未確定で残ることがある。
    private func finish(with suffix: String) {
        settle(showing: false)
        let text = shown + suffix, before = context + text
        reset()
        target.insert(text)
        edited(context: before)
        onUpdate?()
    }

    private func reset() {
        leaveClauses()
        reading = []
        candidates = []
        converted = 0
        hasAll = false
        selected = nil
        shown = ""
        isWaiting = false
        (wasPresent, includesMarked, hadText) = (false, false, false)
        requestId += 1
    }
}
