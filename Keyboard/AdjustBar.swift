// SPDX-License-Identifier: MIT

import UIKit

/// 盤面を調整している間、候補の帯の代わりに出す操作。
final class AdjustBar: UIView {
    var onTarget: ((BoardEditTarget) -> Void)?
    /// 盤面の高さ、または選んだボタンの大きさを変える (+1 / -1)。
    var onScale: ((Double) -> Void)?
    /// 「高さ」を上下に引いた。
    var onHeightDrag: ((UIPanGestureRecognizer) -> Void)?
    /// 「移動」を引いた。
    var onMoveDrag: ((UIPanGestureRecognizer) -> Void)?
    var onUndo: (() -> Void)?
    var onReset: (() -> Void)?
    var onDone: (() -> Void)?

    private let target = UISegmentedControl(items: ["全体", "ボタン"])
    private let grip = UILabel(), mover = UILabel()
    private var smaller = UIButton(), larger = UIButton(), undo = UIButton(), reset = UIButton(), done = UIButton()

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
        grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragHeight)))
        mover.text = "✥移動"
        mover.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragBoard)))
        for label in [grip, mover] {
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 14)
            label.adjustsFontSizeToFitWidth = true
            label.textColor = tintColor
            label.isUserInteractionEnabled = true
            addSubview(label)
        }
        undo = button("戻す", name: "1 つ前に戻す") { [weak self] in self?.onUndo?() }
        reset = button("初期化", name: "初期化") { [weak self] in self?.onReset?() }
        done = button("完了", name: "完了") { [weak self] in self?.onDone?() }
        done.titleLabel?.font = .boldSystemFont(ofSize: 16)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func dragHeight(_ gesture: UIPanGestureRecognizer) { onHeightDrag?(gesture) }

    @objc private func dragBoard(_ gesture: UIPanGestureRecognizer) { onMoveDrag?(gesture) }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        grip.textColor = tintColor
        mover.textColor = tintColor
    }

    func show(target: BoardEditTarget, canScale: Bool, canUndo: Bool, canReset: Bool) {
        self.target.selectedSegmentIndex = target == .board ? 0 : 1
        smaller.isEnabled = canScale
        larger.isEnabled = canScale
        grip.isHidden = target != .board
        mover.isHidden = grip.isHidden
        undo.isEnabled = canUndo
        reset.isEnabled = canReset
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let segment = min(120, bounds.width * 0.28)
        target.frame = CGRect(x: 6, y: 5, width: segment, height: bounds.height - 10)
        let buttons = [smaller, grip, larger, mover, undo, reset, done]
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
