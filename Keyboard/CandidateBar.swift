// SPDX-License-Identifier: MIT

import UIKit

/// 横に並べた候補。候補がないときは、試作の確認用にメモリと速さを出す。
final class CandidateBar: UIView {
    var onChoose: ((Int) -> Void)?
    var onAdjust: (() -> Void)?

    private let scroll = UIScrollView()
    private let status = UILabel()
    private let adjust = UIButton(type: .system)
    private var buttons: [UIButton] = []
    private var titles: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.showsHorizontalScrollIndicator = false
        status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        status.textColor = .secondaryLabel
        status.adjustsFontSizeToFitWidth = true
        addSubview(scroll)
        addSubview(status)
        adjust.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        adjust.accessibilityLabel = "盤面を調整"
        adjust.addAction(UIAction { [weak self] _ in self?.onAdjust?() }, for: .touchUpInside)
        addSubview(adjust)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ candidates: [String], selected: Int?, status text: String, canAdjust: Bool) {
        adjust.isHidden = !canAdjust
        status.isHidden = !candidates.isEmpty
        status.text = text
        if titles != candidates {
            titles = candidates
            while buttons.count < candidates.count { buttons.append(makeButton(buttons.count)) }
            for (index, button) in buttons.enumerated() {
                button.isHidden = index >= candidates.count
                if index < candidates.count { button.setTitle(candidates[index], for: .normal) }
            }
            scroll.contentOffset = .zero
            setNeedsLayout()
            layoutIfNeeded()
        }
        for (index, button) in buttons.enumerated() {
            button.backgroundColor = index == selected ? .systemGray4 : .clear
        }
        if let selected, selected < candidates.count {
            scroll.scrollRectToVisible(buttons[selected].frame, animated: false)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        status.frame = CGRect(x: 12, y: 0, width: max(0, bounds.width - 12 - 52), height: bounds.height)
        adjust.frame = CGRect(x: bounds.width - 48, y: 0, width: 48, height: bounds.height)
        var x: CGFloat = 4
        for button in buttons.prefix(titles.count) {
            let width = max(44, button.intrinsicContentSize.width + 20)
            button.frame = CGRect(x: x, y: 3, width: width, height: bounds.height - 6)
            x += width
        }
        scroll.contentSize = CGSize(width: x + 4, height: bounds.height)
    }

    private func makeButton(_ index: Int) -> UIButton {
        let button = UIButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: 18)
        button.setTitleColor(.label, for: .normal)
        button.layer.cornerRadius = 6
        button.addAction(UIAction { [weak self] _ in self?.onChoose?(index) }, for: .touchUpInside)
        scroll.addSubview(button)
        return button
    }
}
