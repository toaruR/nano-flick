// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

/// 横に並べた候補。候補がないときは、試作の確認用にメモリと速さを出す。
final class CandidateBar: UIView {
    var onAdjust: (() -> Void)?
    var onDismiss: (() -> Void)?
    /// 読みの中の位置をたたいた。
    var onReadingCaret: ((Int) -> Void)?
    /// すべての候補の一覧を開く、または閉じる。
    var onExpand: (() -> Void)?
    /// 状態の表示を 2 回続けてたたいた。
    var onReport: (() -> Void)?
    let list = CandidateList(isGrid: false)

    private let meaning = UILabel()
    private let status = UILabel()
    private let reading = ReadingStrip()
    private let report = UIButton(type: .custom)
    private let adjust = UIButton(type: .system)
    private let dismiss = UIButton(type: .system)
    private let expand = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        status.adjustsFontSizeToFitWidth = true
        meaning.font = .systemFont(ofSize: 10)
        for label in [status, meaning] { label.textColor = .secondaryLabel }
        adjust.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        adjust.accessibilityLabel = "盤面を調整"
        adjust.addAction(UIAction { [weak self] _ in self?.onAdjust?() }, for: .touchUpInside)
        dismiss.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
        dismiss.accessibilityLabel = "キーボードを閉じる"
        dismiss.addAction(UIAction { [weak self] _ in self?.onDismiss?() }, for: .touchUpInside)
        expand.tintColor = .secondaryLabel
        expand.addAction(UIAction { [weak self] _ in self?.onExpand?() }, for: .touchUpInside)
        report.addAction(UIAction { [weak self] _ in self?.onReport?() }, for: .touchDownRepeat)
        reading.onCaret = { [weak self] in self?.onReadingCaret?($0) }
        for part in [list, reading, meaning, status, report, dismiss, adjust, expand] { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ state: CandidateState, reading edited: (text: String, caret: Int)?, meaning text: String?, status statusText: String, canAdjust: Bool, isExpanded: Bool) {
        let isEmpty = state.titles.isEmpty && edited == nil
        reading.isHidden = edited == nil
        if let edited { reading.show(edited.text, caret: edited.caret) }
        list.isHidden = isEmpty || edited != nil
        list.show(state)
        meaning.text = isEmpty || isExpanded ? nil : text
        status.isHidden = !isEmpty
        report.isHidden = !isEmpty
        status.text = statusText
        adjust.isHidden = !(isEmpty && canAdjust)
        dismiss.isHidden = adjust.isHidden
        expand.isHidden = !(state.titles.count > 3 || isExpanded)
        expand.setImage(UIImage(systemName: isExpanded ? "chevron.up" : "chevron.down"), for: .normal)
        expand.accessibilityLabel = isExpanded ? "候補一覧を閉じる" : "すべての候補を表示"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side: CGFloat = expand.isHidden ? 0 : 40
        // 意味があるときだけ、候補の下に 1 行を空ける
        let caption: CGFloat = meaning.text == nil ? 0 : 13
        list.frame = CGRect(x: 0, y: 0, width: max(0, bounds.width - side), height: bounds.height - caption)
        reading.frame = bounds
        meaning.frame = CGRect(x: 14, y: bounds.height - caption - 1, width: max(0, bounds.width - side - 18), height: caption)
        expand.frame = CGRect(x: bounds.width - 40, y: 0, width: 40, height: bounds.height)
        status.frame = CGRect(x: 12, y: 0, width: max(0, bounds.width - 12 - 100), height: bounds.height)
        report.frame = status.frame
        dismiss.frame = CGRect(x: bounds.width - 96, y: 0, width: 48, height: bounds.height)
        adjust.frame = CGRect(x: bounds.width - 48, y: 0, width: 48, height: bounds.height)
    }
}
