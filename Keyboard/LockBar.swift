// SPDX-License-Identifier: MIT

import UIKit

/// 盤面の調整がロックされているときに、候補の帯の代わりに出す。
/// キーボードの中には、価格や購入のボタンを置かない (App Store の規則 4.4)。
final class LockBar: UIView {
    /// 盤面を標準の形に戻す。
    var onReset: (() -> Void)?
    var onClose: (() -> Void)?
    var canReset = false { didSet { reset.isEnabled = canReset } }

    private static let resetTitle = "標準に戻す"
    private let message = UILabel()
    private let reset = UIButton(type: .system), close = UIButton(type: .system)
    /// 戻すと元の形は残らないので、2 回押したときだけ戻す。
    private var isConfirming = false {
        didSet { reset.setTitle(isConfirming ? "もう一度押すと戻る" : Self.resetTitle, for: .normal) }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        message.text = "盤面の調整はロック中です。アプリで確認できます"
        message.font = .systemFont(ofSize: 13)
        message.textColor = .secondaryLabel
        message.numberOfLines = 2
        message.adjustsFontSizeToFitWidth = true
        message.minimumScaleFactor = 0.7
        reset.setTitle(Self.resetTitle, for: .normal)
        reset.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.isConfirming { self.onReset?() } else { self.isConfirming = true }
        }, for: .touchUpInside)
        close.setTitle("閉じる", for: .normal)
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        for button in [reset, close] {
            button.titleLabel?.font = .systemFont(ofSize: 14)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
        }
        for part in [message, reset, close] { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHidden: Bool { didSet { if isHidden { isConfirming = false } } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let closeWidth: CGFloat = 60, resetWidth: CGFloat = 120
        close.frame = CGRect(x: bounds.width - closeWidth, y: 0, width: closeWidth, height: bounds.height)
        reset.frame = CGRect(x: close.frame.minX - resetWidth, y: 0, width: resetWidth, height: bounds.height)
        message.frame = CGRect(x: 10, y: 0, width: max(0, reset.frame.minX - 16), height: bounds.height)
    }
}
