// SPDX-License-Identifier: MIT

import UIKit

/// 学習した候補を長押ししたときに、候補の帯の代わりに出す。消してよいか尋ねる。
final class ForgetBar: UIView {
    var onForget: (() -> Void)?
    var onCancel: (() -> Void)?

    private let question = UILabel()
    private let forget = UIButton(type: .system), cancel = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        question.font = .systemFont(ofSize: 15)
        question.adjustsFontSizeToFitWidth = true
        question.minimumScaleFactor = 0.8
        question.lineBreakMode = .byTruncatingMiddle
        forget.setTitle("消す", for: .normal)
        forget.setTitleColor(.systemRed, for: .normal)
        forget.addAction(UIAction { [weak self] _ in self?.onForget?() }, for: .touchUpInside)
        cancel.setTitle("やめる", for: .normal)
        cancel.setTitleColor(.label, for: .normal)
        cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        for button in [forget, cancel] {
            button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
            button.backgroundColor = KeyColors.function
            button.layer.cornerRadius = 6
        }
        for part in [question, cancel, forget] { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ words: [String]) {
        question.text = words.map { "「\($0)」" }.joined() + "を学習から消しますか？"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = min(34, bounds.height), y = (bounds.height - height) / 2
        forget.frame = CGRect(x: bounds.width - 6 - 58, y: y, width: 58, height: height)
        cancel.frame = CGRect(x: forget.frame.minX - 8 - 66, y: y, width: 66, height: height)
        question.frame = CGRect(x: 12, y: 0, width: max(0, cancel.frame.minX - 20), height: bounds.height)
    }
}
