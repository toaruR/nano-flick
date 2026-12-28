// SPDX-License-Identifier: MIT

import NanoEngine
import NanoFlickCore
import UIKit

final class KeyboardViewController: UIInputViewController, TextTarget {
    /// 画面を開き直してもモデルを読み直さないように、プロセスで 1 つだけ持つ。
    private static let engine = NanoEngine()
    private static let barHeight: CGFloat = 42

    private let board = BoardView()
    private let bar = CandidateBar()
    private var layout = LayoutId.kana
    private var isShifted = false
    private var engineState = "変換を準備中"
    private var height: NSLayoutConstraint?
    private var watch: Timer?

    private lazy var composer: Composer = Composer(target: self, converter: .init(
        start: { [weak self] request in
            Self.engine.convert(id: request.id, context: request.context, reading: request.reading) { results in
                DispatchQueue.main.async { self?.composer.receive(results, for: request.id) }
            }
        },
        wait: { Self.engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ))

    // MARK: - 画面

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(bar)
        view.addSubview(board)
        board.onAction = { [weak self] in self?.perform($0) }
        bar.onChoose = { [weak self] in self?.composer.choose($0) }
        composer.onUpdate = { [weak self] in self?.refresh() }

        let model = Bundle(for: Self.self).bundleURL.appendingPathComponent("model").path
        Self.engine.open(model: model) { ok in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.engineState = ok ? "" : "変換を開始できません。かなだけ入力できます"
                if ok { self.composer.converterReady() }
                self.refresh()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateHeight()
        refresh()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.composer.dropIfLost() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch?.invalidate()
        watch = timer
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        watch?.invalidate()
        watch = nil
        composer.abandon()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeight()
        let area = view.bounds.inset(by: UIEdgeInsets(top: 0, left: view.safeAreaInsets.left, bottom: 0, right: view.safeAreaInsets.right))
        bar.frame = CGRect(x: area.minX, y: 0, width: area.width, height: Self.barHeight)
        board.frame = CGRect(x: area.minX + 3, y: Self.barHeight, width: area.width - 6, height: max(0, area.height - Self.barHeight - 3))
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        Self.engine.releaseCaches()
    }

    private func updateHeight() {
        let screen = view.window?.windowScene?.screen.bounds ?? UIScreen.main.bounds
        let value: CGFloat = screen.width > screen.height ? 200 : 270
        if let height {
            if height.constant != value { height.constant = value }
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: value)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            height = constraint
        }
    }

    private func refresh() {
        let enter = switch textDocumentProxy.returnKeyType {
        case .go: "開く"
        case .search, .google, .yahoo: "検索"
        case .send: "送信"
        case .done: "完了"
        case .next: "次へ"
        default: "改行"
        }
        board.show(Layouts.keys(layout, needsGlobe: needsInputModeSwitchKey, isComposing: composer.isComposing, enterLabel: enter),
                   isShifted: isShifted)
        let memory = NanoEngine.memory
        func mb(_ bytes: Int) -> String { String(format: "%.0f", Double(bytes) / 1_048_576) }
        let status = engineState.isEmpty
            ? "メモリ \(mb(memory.now))MB（最大 \(mb(memory.peak))、残り \(mb(memory.left))）  変換 \(String(format: "%.0f", Self.engine.milliseconds))ms"
            : engineState
        bar.show(composer.candidates, selected: composer.selected, status: status)
    }

    // MARK: - 入力

    private func perform(_ action: KeyAction) {
        switch action {
        case .kana(let c): composer.type(c)
        case .text(let text): composer.insertDirectly(isShifted ? text.uppercased() : text)
        case .modifyKana: composer.modifyLast()
        case .shift: isShifted.toggle()
        case .delete: composer.delete()
        case .space: composer.space()
        case .enter: composer.enter()
        case .switchLayout(let next):
            layout = next
            isShifted = false
        case .nextKeyboard:
            composer.commit()
            advanceToNextInputMode()
        case .dismiss:
            composer.commit()
            dismissKeyboard()
        }
        refresh()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        composer.dropIfLost()
        refresh()
    }

    // MARK: - TextTarget

    var textBefore: String { textDocumentProxy.documentContextBeforeInput ?? "" }

    func setMarked(_ text: String) {
        textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
    }

    func insert(_ text: String) { textDocumentProxy.insertText(text) }
    func deleteBackward() { textDocumentProxy.deleteBackward() }
    func unmark() { textDocumentProxy.unmarkText() }
}
