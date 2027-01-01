// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

/// 横に並べた候補。直前の確定の続きを出すときは、右端のボタンを残す。候補がないときは、配列の切り替えと、設定でオンなら確認用のメモリと速さを出す。
final class CandidateBar: UIView {
    var onAdjust: (() -> Void)?
    var onDismiss: (() -> Void)?
    /// 盤面の形 (0 から) を選んだ。
    var onSlot: ((Int) -> Void)?
    /// 読みの中の位置をたたいた。
    var onReadingCaret: ((Int) -> Void)?
    /// すべての候補の一覧を開く、または閉じる。
    var onExpand: (() -> Void)?
    let list = CandidateList(isGrid: false)

    private let meaning = UILabel()
    private let status = UILabel()
    private let slots = UISegmentedControl(items: (1...ShapeSlots.count).map { "\($0)" })
    private let reading = ReadingStrip()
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
        reading.onCaret = { [weak self] in self?.onReadingCaret?($0) }
        slots.accessibilityLabel = "盤面の配列"
        // 打つ間ずっと見えるので、選んでいる番号も白く浮かせず、薄い塗りと字の濃さだけで示す
        slots.selectedSegmentTintColor = .tertiarySystemFill
        slots.setTitleTextAttributes([.foregroundColor: UIColor.tertiaryLabel], for: .normal)
        slots.setTitleTextAttributes([.foregroundColor: UIColor.secondaryLabel], for: .selected)
        slots.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onSlot?(self.slots.selectedSegmentIndex)
        }, for: .valueChanged)
        for part in [list, reading, meaning, status, slots, dismiss, adjust, expand] { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ state: CandidateState, reading edited: (text: String, caret: Int)?, meaning text: String?, status statusText: String, slot: Int, canDismiss: Bool, canAdjust: Bool, isPredictingNext: Bool, isExpanded: Bool) {
        let isEmpty = state.titles.isEmpty && edited == nil
        let showsIdleControls = isEmpty || isPredictingNext
        reading.isHidden = edited == nil
        if let edited { reading.show(edited.text, caret: edited.caret) }
        list.isHidden = isEmpty || edited != nil
        list.show(state)
        meaning.text = isEmpty || isExpanded ? nil : text
        status.isHidden = !isEmpty
        status.text = statusText
        adjust.isHidden = !(showsIdleControls && canAdjust)
        dismiss.isHidden = !(showsIdleControls && canDismiss)
        slots.isHidden = !(isEmpty && canAdjust)
        slots.selectedSegmentIndex = slot
        expand.isHidden = isPredictingNext || !(state.titles.count > 3 || isExpanded)
        expand.setImage(UIImage(systemName: isExpanded ? "chevron.up" : "chevron.down"), for: .normal)
        expand.accessibilityLabel = isExpanded ? "候補一覧を閉じる" : "すべての候補を表示"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rightButtons: CGFloat = (!adjust.isHidden ? 48 : 0) + (!dismiss.isHidden ? 48 : 0)
        let side: CGFloat = rightButtons > 0 ? rightButtons : expand.isHidden ? 0 : 40
        // 意味があるときだけ、候補の下に 1 行を空ける
        let caption: CGFloat = meaning.text == nil ? 0 : 13
        list.frame = CGRect(x: 0, y: 0, width: max(0, bounds.width - side), height: bounds.height - caption)
        reading.frame = bounds
        meaning.frame = CGRect(x: 14, y: bounds.height - caption - 1, width: max(0, bounds.width - side - 18), height: caption)
        expand.frame = CGRect(x: bounds.width - 40, y: 0, width: 40, height: bounds.height)
        slots.frame = CGRect(x: 6, y: 6, width: 108, height: bounds.height - 12)
        let statusLeft: CGFloat = slots.isHidden ? 12 : 122
        let statusRight: CGFloat = rightButtons > 0 ? rightButtons + 4 : 4
        status.frame = CGRect(x: statusLeft, y: 0, width: max(0, bounds.width - statusLeft - statusRight), height: bounds.height)
        dismiss.frame = CGRect(x: bounds.width - (adjust.isHidden ? 48 : 96), y: 0, width: 48, height: bounds.height)
        adjust.frame = CGRect(x: bounds.width - 48, y: 0, width: 48, height: bounds.height)
    }
}
