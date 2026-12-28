// SPDX-License-Identifier: MIT

import Foundation

/// 入力欄。iOS では UITextDocumentProxy。
@MainActor
public protocol TextTarget: AnyObject {
    var textBefore: String { get }
    /// 未確定の文字を置き換える。
    func setMarked(_ text: String)
    /// 未確定があれば置き換えて確定し、なければそのまま入れる。
    func insert(_ text: String)
    func deleteBackward()
    /// 未確定の文字を、今のまま入力欄に残して終わらせる。
    func unmark()
}

public struct ConversionRequest: Sendable, Equatable {
    public let id: Int
    /// 未確定より前の文。変換の手がかりにする。
    public let context: String
    public let reading: String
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
    public var onUpdate: (() -> Void)?
    public var isComposing: Bool { !reading.isEmpty }

    private unowned let target: TextTarget
    private let converter: Converter
    private let now: () -> Double
    private var context = ""
    private var requestId = 0
    /// 今の読みの変換結果がまだ届いていない。
    private var isWaiting = false
    private var lastEdit = -Double.infinity
    /// 自分で確定した直後の文脈。入力欄から読めるようになるまでの代わり。
    private var committedContext: String?
    /// 今の未確定が、入力欄の文脈に一度は見えた。
    private var wasVisible = false

    public init(target: TextTarget, converter: Converter,
                now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.target = target
        self.converter = converter
        self.now = now
    }

    // MARK: - キー

    public func type(_ c: Character) {
        dropIfLost()
        if selected != nil || reading.count >= Self.maxReading { commit() }
        if !isComposing {
            // 記号だけを変換しても意味がないので、文の途中でなければそのまま入れる
            guard Kana.isKana(c) else {
                insertDirectly(String(c))
                return
            }
            context = currentContext()
        }
        reading.append(c)
        show(shown + String(c))
        requestConversion()
    }

    /// 英字や数字など。未確定があれば確定して、その後ろに入れる。
    public func insertDirectly(_ text: String) {
        dropIfLost()
        guard isComposing else {
            target.insert(text)
            edited(context: nil)
            return
        }
        // 確定と文字を別々に入れると、iOS では順番が入れ替わることがある
        finish(with: text)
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
        guard selected == nil, let next = Kana.next(after: reading.last!) else { return }
        reading[reading.count - 1] = next
        replaceReading()
    }

    public func delete() {
        dropIfLost()
        guard isComposing else {
            target.deleteBackward()
            edited(context: nil)
            return
        }
        if selected != nil {
            // 候補選びをやめて、最初の変換に戻す
            selected = nil
            show(candidates[0])
            onUpdate?()
            return
        }
        reading.removeLast()
        guard isComposing else {
            let before = context
            reset()
            target.setMarked("")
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
        settle()
        guard candidates.count > 1 else { return }
        select(((selected ?? 0) + 1) % candidates.count)
    }

    public func enter() {
        dropIfLost()
        if isComposing { commit() } else { insertDirectly("\n") }
    }

    /// 候補を押した。選んで確定する。
    public func choose(_ index: Int) {
        dropIfLost()
        guard isComposing, candidates.indices.contains(index) else { return }
        isWaiting = false
        select(index)
        commit()
    }

    public func commit() {
        guard isComposing else { return }
        finish(with: "")
    }

    // MARK: - 変換の結果

    /// 古い読みの結果は捨てる。
    public func receive(_ results: [String], for id: Int) {
        guard id == requestId, isWaiting, isComposing else { return }
        accept(results)
    }

    /// 変換の準備ができた。それまでに打った分を変換し直す。
    public func converterReady() {
        if isComposing, selected == nil { requestConversion() }
    }

    // MARK: - 入力欄の変化

    /// 送信や別の場所へのタップで、入力欄から未確定が消えていたら忘れる。キーを押したときと、未確定の間は定期的に呼ぶ。
    @discardableResult
    public func dropIfLost() -> Bool {
        guard isComposing, now() - lastEdit > Self.settleTime else { return false }
        let before = target.textBefore
        // 文脈は文の途中で切れることがあるので、短いほうが長いほうの末尾にあれば見えているとみなす
        if !before.isEmpty, before.hasSuffix(shown) || shown.hasSuffix(before) {
            wasVisible = true
            return false
        }
        // 未確定を文脈に含めない入力欄もあるので、一度も見えていなければ判断しない
        guard wasVisible else { return false }
        abandon()
        return true
    }

    /// 未確定を、今のまま入力欄に残して終わらせる。欄を離れるときに使う。
    /// WebKit は消えた未確定を覚え続け、以後の入力を無視するので、必ず unmark する。
    public func abandon() {
        committedContext = nil
        guard isComposing else { return }
        reset()
        target.unmark()
        onUpdate?()
    }

    /// 入力欄が変わった。前に確定した文を手がかりに使わない。
    public func forgetContext() {
        committedContext = nil
    }

    // MARK: - 内部

    private func currentContext() -> String {
        let text = committedContext.flatMap { now() - lastEdit <= Self.settleTime ? $0 : nil } ?? target.textBefore
        // 前の行は別の話題のことが多い
        return String((text.split(separator: "\n", omittingEmptySubsequences: false).last ?? "").suffix(Self.contextLength))
    }

    private func edited(context: String?) {
        lastEdit = now()
        committedContext = context
    }

    private func show(_ text: String) {
        shown = text
        target.setMarked(text)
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

    /// 変換の結果を待つ。
    public func settle() {
        guard isWaiting else { return }
        accept(converter.wait(ConversionRequest(id: requestId, context: context, reading: String(reading))) ?? [])
    }

    private func accept(_ results: [String]) {
        isWaiting = false
        let kana = String(reading)
        var seen = Set<String>()
        candidates = (results + [kana, Kana.katakana(kana)]).filter { !$0.isEmpty && seen.insert($0).inserted }
        if shown != candidates[0] { show(candidates[0]) }
        onUpdate?()
    }

    private func finish(with suffix: String) {
        settle()
        let text = shown + suffix, before = context + text
        reset()
        target.insert(text)
        edited(context: before)
        onUpdate?()
    }

    private func reset() {
        reading = []
        candidates = []
        selected = nil
        shown = ""
        isWaiting = false
        wasVisible = false
        requestId += 1
    }
}
