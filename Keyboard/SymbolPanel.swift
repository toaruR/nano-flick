// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

private final class SymbolCell: UICollectionViewCell {
    static let id = "symbol"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.4
        label.baselineAdjustment = .alignCenters
        label.font = .systemFont(ofSize: 15)
        contentView.layer.cornerRadius = 8
        contentView.addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { recolor() } }

    func show(_ text: String) {
        label.text = text
        accessibilityLabel = text
        recolor()
    }

    private func recolor() {
        contentView.backgroundColor = isHighlighted ? KeyColors.pressed : KeyColors.character
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds.insetBy(dx: 5, dy: 0)
    }
}

/// 絵文字と顔文字の一覧。盤面の場所に出す。
final class SymbolPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onChoose: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let flow = UICollectionViewFlowLayout()
    private lazy var list: UICollectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
    private let emoji = EmojiView()
    /// 種類を選ぶ帯。
    private let tabs = CandidateList(isGrid: false)
    private let close = UIButton(type: .system)
    private var groups: [SymbolGroup] = []
    private var kind = SymbolKind.emoji
    private var current = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        flow.minimumInteritemSpacing = 4
        flow.minimumLineSpacing = 4
        flow.sectionInset = UIEdgeInsets(top: 2, left: 4, bottom: 10, right: 4)
        list.backgroundColor = .clear
        list.hideEdgeEffects()
        list.dataSource = self
        list.delegate = self
        list.register(SymbolCell.self, forCellWithReuseIdentifier: SymbolCell.id)
        close.setTitle("あいう", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 15)
        close.accessibilityLabel = "キーボードに戻る"
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        close.setTitleColor(.label, for: .normal)
        close.backgroundColor = KeyColors.function
        close.layer.cornerRadius = 8
        tabs.onChoose = { [weak self] in self?.open($0) }
        emoji.onChoose = { [weak self] in self?.onChoose?($0) }
        emoji.onGroup = { [weak self] in self?.select($0) }
        for part in [list, emoji, tabs, close] as [UIView] { addSubview(part) }
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ kind: SymbolKind, groups: [SymbolGroup]) {
        self.kind = kind
        self.groups = groups
        isHidden = false
        list.isHidden = kind == .emoji
        emoji.isHidden = kind != .emoji
        list.reloadData()
        list.setContentOffset(.zero, animated: false)
        if kind == .emoji { emoji.show(groups) }
        select(0)
    }

    func hide() {
        guard !isHidden else { return }
        isHidden = true
        groups = []
        list.reloadData()
        // 変換と同時にメモリを使わないように、閉じるたびに手放す
        emoji.release()
    }

    private func open(_ group: Int) {
        guard groups.indices.contains(group) else { return }
        select(group)
        if kind == .emoji {
            emoji.open(group)
            return
        }
        list.layoutIfNeeded()
        guard let first = flow.layoutAttributesForItem(at: IndexPath(item: 0, section: group)) else { return }
        let bottom = max(0, flow.collectionViewContentSize.height - list.bounds.height)
        list.setContentOffset(CGPoint(x: 0, y: min(bottom, first.frame.minY - flow.sectionInset.top)), animated: false)
    }

    private func select(_ group: Int) {
        guard groups.indices.contains(group) else { return }
        current = group
        var state = CandidateState()
        state.titles = groups.map(\.title)
        state.selected = group
        state.pages.update(total: groups.count, selected: group, isNew: true)
        tabs.show(state)
    }

    func scrollViewDidScroll(_ view: UIScrollView) {
        // 指で動かしたときだけ、見えている種類に合わせる
        guard view.isDragging || view.isDecelerating,
              let top = list.indexPathForItem(at: CGPoint(x: 24, y: view.contentOffset.y + 24)), top.section != current else { return }
        select(top.section)
    }

    func numberOfSections(in view: UICollectionView) -> Int { groups.count }

    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { kind == .emoji ? 0 : groups[section].items.count }

    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: SymbolCell.id, for: path) as! SymbolCell
        cell.show(groups[path.section].items[path.item])
        return cell
    }

    func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
        onChoose?(groups[path.section].items[path.item])
    }

    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt path: IndexPath) -> CGSize {
        let width = max(1, bounds.width - 8), ideal: CGFloat = 116
        let columns = max(1, ((width + 4) / ideal).rounded(.down))
        return CGSize(width: ((width - 4 * (columns - 1)) / columns).rounded(.down), height: 36)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bar: CGFloat = 36, y = max(0, bounds.height - bar)
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, y - 4))
        if list.frame != area {
            list.frame = area
            flow.invalidateLayout()
        }
        emoji.frame = area
        close.frame = CGRect(x: max(0, bounds.width - 66), y: y, width: 62, height: bar)
        tabs.frame = CGRect(x: 4, y: y, width: max(0, bounds.width - 74), height: bar)
    }
}
