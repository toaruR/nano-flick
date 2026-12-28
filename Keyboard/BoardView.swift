// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

private extension FlickKey {
    var symbol: String? {
        switch action {
        case .delete: "delete.left"
        case .nextKeyboard: "globe"
        case .dismiss: "keyboard.chevron.compact.down"
        default: nil
        }
    }

    var isCharacter: Bool {
        switch action {
        case .kana, .text, .modifyKana, .shift, .space: true
        default: false
        }
    }
}

/// ボタン 1 個。タッチは BoardView がまとめて受ける。
private final class KeyView: UIView {
    var onActivate: (() -> Void)?
    private let label = UILabel()
    private let icon = UIImageView()
    private var key: FlickKey?
    private var isShifted = false
    private var pressed: FlickDirection?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        layer.cornerRadius = 7
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        icon.contentMode = .center
        icon.tintColor = .label
        for view in [label, icon] {
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        onActivate?()
        return true
    }

    func configure(_ key: FlickKey, isShifted: Bool) {
        guard self.key != key || self.isShifted != isShifted else { return }
        self.key = key
        self.isShifted = isShifted
        accessibilityLabel = key.name
        icon.image = key.symbol.flatMap { UIImage(systemName: $0) }
        refresh()
    }

    func setPressed(_ direction: FlickDirection?) {
        guard pressed != direction else { return }
        pressed = direction
        refresh()
    }

    private func refresh() {
        guard let key else { return }
        var text = key.label
        var size: CGFloat = text.count == 1 ? 24 : 16
        if let pressed, pressed != .center {
            // 割り当てのない方向では空になり、何も入らないと分かる
            text = key.preview(for: pressed)
            size = 28
        }
        if isShifted, key.isCharacter { text = text.uppercased() }
        label.text = key.symbol == nil ? text : nil
        label.font = .systemFont(ofSize: size)
        let isActive = key.action == .shift && isShifted
        if pressed != nil || isActive {
            backgroundColor = .systemGray3
        } else {
            backgroundColor = key.isCharacter ? .secondarySystemGroupedBackground : .systemGray4
        }
    }
}

/// 12 キーの盤面。
final class BoardView: UIView, UIInputViewAudioFeedback {
    var onAction: ((KeyAction) -> Void)?
    var enableInputClicksWhenVisible: Bool { true }

    private struct Press {
        let key: FlickKey
        let start: CGPoint
        var timer: Timer?
    }

    private var keys: [FlickKey] = []
    private var views: [String: KeyView] = [:]
    private var presses: [UITouch: Press] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ keys: [FlickKey], isShifted: Bool) {
        self.keys = keys
        let slots = Set(keys.map(\.slot))
        for (slot, view) in views where !slots.contains(slot) {
            view.removeFromSuperview()
            views[slot] = nil
        }
        for key in keys {
            let view = views[key.slot] ?? KeyView()
            if view.superview == nil {
                views[key.slot] = view
                addSubview(view)
            }
            view.onActivate = { [weak self] in self?.onAction?(key.action) }
            view.configure(key, isShifted: isShifted)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for key in keys { views[key.slot]?.frame = cell(of: key).insetBy(dx: 3, dy: 3) }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { for touch in presses.keys { cancel(touch) } }
    }

    private func cell(of key: FlickKey) -> CGRect {
        let width = bounds.width / CGFloat(Layouts.columns), height = bounds.height / CGFloat(Layouts.rows)
        return CGRect(x: CGFloat(key.column) * width, y: CGFloat(key.row) * height,
                      width: width, height: height * CGFloat(key.rows))
    }

    // MARK: - タッチ

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            guard let key = keys.first(where: { cell(of: $0).contains(point) }) else { continue }
            // 両手で速く打つと次の指が先に触れる。打った順に入るよう、前の指をここで確定する
            for earlier in presses.keys { finish(earlier) }
            presses[touch] = Press(key: key, start: point)
            views[key.slot]?.setPressed(.center)
            UIDevice.current.playInputClick()
            if key.action == .delete {
                onAction?(.delete)
                repeatDelete(touch, after: 0.4)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let press = presses[touch], !press.key.flicks.isEmpty else { continue }
            views[press.key.slot]?.setPressed(direction(of: touch, press))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { finish(touch) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { cancel(touch) }
    }

    private func direction(of touch: UITouch, _ press: Press) -> FlickDirection {
        let point = touch.location(in: self)
        return FlickDirection(dx: Double(point.x - press.start.x), dy: Double(point.y - press.start.y))
    }

    private func finish(_ touch: UITouch) {
        guard let press = presses[touch] else { return }
        cancel(touch)
        guard press.key.action != .delete else { return }
        if press.key.flicks.isEmpty {
            // 押し間違えたら、ボタンの外で離せば取り消せる
            if cell(of: press.key).contains(touch.location(in: self)) { onAction?(press.key.action) }
        } else if let action = press.key.action(for: direction(of: touch, press)) {
            onAction?(action)
        }
    }

    private func cancel(_ touch: UITouch) {
        guard let press = presses.removeValue(forKey: touch) else { return }
        press.timer?.invalidate()
        views[press.key.slot]?.setPressed(nil)
    }

    private func repeatDelete(_ touch: UITouch, after delay: TimeInterval) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.presses[touch] != nil else { return }
                self.onAction?(.delete)
                self.repeatDelete(touch, after: 0.075)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        presses[touch]?.timer = timer
    }
}
