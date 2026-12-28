// SPDX-License-Identifier: MIT

import UIKit

/// 盤面を調整している間、候補の帯の代わりに出す操作。
final class AdjustBar: UIView {
    var onTarget: ((BoardEditTarget) -> Void)?
    /// 盤面の高さ、または選んだボタンの大きさを変える (+1 / -1)。
    var onScale: ((Double) -> Void)?
    /// 「高さ」を上下に引いた。
    var onHeightDrag: ((UIPanGestureRecognizer) -> Void)?
    var onUndo: (() -> Void)?
    var onReset: (() -> Void)?
    var onDone: (() -> Void)?
    /// 覚えた表記をすべて消す。
    var onForget: (() -> Void)?

    private let target = UISegmentedControl(items: ["全体", "ボタン"])
    private let grip = UILabel()
    private var smaller = UIButton(), larger = UIButton(), undo = UIButton(), reset = UIButton(), forget = UIButton(), done = UIButton()
    /// 戻せないので、1 回目は確かめるだけにする。
    private var isAsking = false { didSet { showForget() } }
    private var askTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        target.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onTarget?(self.target.selectedSegmentIndex == 0 ? .board : .keys)
        }, for: .valueChanged)
        addSubview(target)
        smaller = button("−", name: "小さく") { [weak self] in self?.onScale?(-1) }
        larger = button("＋", name: "大きく") { [weak self] in self?.onScale?(1) }
        grip.text = "↕\u{FE0E}高さ" // FE0E: 絵文字にしない
        grip.textAlignment = .center
        grip.font = .systemFont(ofSize: 14)
        grip.adjustsFontSizeToFitWidth = true
        grip.textColor = tintColor
        grip.isUserInteractionEnabled = true
        grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragHeight)))
        addSubview(grip)
        undo = button("戻す", name: "1 つ前に戻す") { [weak self] in self?.onUndo?() }
        reset = button("初期化", name: "初期化") { [weak self] in self?.onReset?() }
        forget = button("", name: "") { [weak self] in self?.pressForget() }
        forget.titleLabel?.font = .systemFont(ofSize: 12)
        forget.titleLabel?.numberOfLines = 2
        forget.titleLabel?.textAlignment = .center
        showForget()
        done = button("完了", name: "完了") { [weak self] in self?.onDone?() }
        done.titleLabel?.font = .boldSystemFont(ofSize: 16)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func dragHeight(_ gesture: UIPanGestureRecognizer) { onHeightDrag?(gesture) }

    private func pressForget() {
        askTimer?.invalidate()
        guard !isAsking else {
            isAsking = false
            onForget?()
            return
        }
        isAsking = true
        askTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.isAsking = false }
        }
    }

    private func showForget() {
        forget.setTitle(isAsking ? "本当に\n消す？" : "学習を\n消す", for: .normal)
        forget.accessibilityLabel = isAsking ? "もう一度押すと、覚えた表記をすべて消す" : "覚えた表記をすべて消す"
        forget.tintColor = isAsking ? .systemRed : nil
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        grip.textColor = tintColor
    }

    func show(target: BoardEditTarget, canScale: Bool, canUndo: Bool, canReset: Bool, canForget: Bool) {
        self.target.selectedSegmentIndex = target == .board ? 0 : 1
        smaller.isEnabled = canScale
        larger.isEnabled = canScale
        grip.isHidden = target != .board
        undo.isEnabled = canUndo
        reset.isEnabled = canReset
        forget.isEnabled = canForget
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let segment = min(120, bounds.width * 0.28)
        target.frame = CGRect(x: 6, y: 5, width: segment, height: bounds.height - 10)
        let buttons = [smaller, grip, larger, undo, reset, forget, done]
        let width = max(0, bounds.width - segment - 12) / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: segment + 6 + width * CGFloat(index), y: 0, width: width, height: bounds.height)
        }
    }

    private func button(_ title: String, name: String, _ action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.accessibilityLabel = name
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        addSubview(button)
        return button
    }
}
