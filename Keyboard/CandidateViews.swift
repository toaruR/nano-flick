// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

/// 候補の見せ方で、帯と一覧に共通のもの。
struct CandidateState: Equatable {
    var titles: [String] = []
    var selected: Int?
    var pages = CandidatePages()
}

extension UIScrollView {
    /// iOS 26 からは、端に近い中身をぼかす。帯は低く、全体がぼけて読めなくなるので使わない。
    func hideEdgeEffects() {
        for edge in [topEdgeEffect, leftEdgeEffect, bottomEdgeEffect, rightEdgeEffect] { edge.isHidden = true }
    }
}

/// 候補 1 つ。
private final class CandidateCell: UICollectionViewCell {
    static let id = "candidate"
    private let label = UILabel()
    private let plate = UIView()
    private let line = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        plate.layer.shadowOffset = CGSize(width: 0, height: 1)
        plate.layer.shadowRadius = 0
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        line.backgroundColor = .separator
        for part in [plate, label, line] { contentView.addSubview(part) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, isSelected: Bool, isAction: Bool, inGrid: Bool, hasLine: Bool) {
        label.text = text
        label.font = .systemFont(ofSize: isAction ? 14 : 16, weight: isSelected || isAction ? .semibold : .regular)
        label.textColor = isAction ? .tintColor : .label
        plate.isHidden = !(isSelected || inGrid)
        plate.backgroundColor = isSelected ? KeyColors.chosenCandidate : KeyColors.candidate
        plate.layer.cornerRadius = inGrid ? 8 : 6
        plate.layer.shadowColor = KeyColors.shadow.resolvedColor(with: traitCollection).cgColor
        plate.layer.shadowOpacity = 1
        line.isHidden = !hasLine
        accessibilityLabel = text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let box = contentView.bounds
        plate.frame = box.insetBy(dx: 1, dy: 1)
        label.frame = box.insetBy(dx: 8, dy: 0)
        line.frame = CGRect(x: box.maxX + 2.5, y: (box.height - 18) / 2, width: 1, height: 18)
    }
}

/// 候補を並べる。画面に見えている分だけを作るので、候補が何百あってもメモリは増えない。
final class CandidateList: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    var onChoose: ((Int) -> Void)?
    var onTurn: ((Int) -> Void)?
    /// 長押しで消せる候補か。違えば、長く押してもふつうのタップになる。
    var canHold: ((Int) -> Bool)?
    var onHold: ((Int) -> Void)?

    private enum Item { case previous, candidate(Int), next }

    private static let font = UIFont.systemFont(ofSize: 16, weight: .semibold)
    private let isGrid: Bool
    private let flow = UICollectionViewFlowLayout()
    private lazy var list: UICollectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
    private var state = CandidateState()

    init(isGrid: Bool) {
        self.isGrid = isGrid
        super.init(frame: .zero)
        flow.scrollDirection = isGrid ? .vertical : .horizontal
        flow.minimumInteritemSpacing = 6
        flow.minimumLineSpacing = 6
        flow.sectionInset = UIEdgeInsets(top: isGrid ? 2 : 0, left: 6, bottom: isGrid ? 2 : 0, right: 6)
        list.backgroundColor = .clear
        list.showsHorizontalScrollIndicator = false
        list.hideEdgeEffects()
        list.dataSource = self
        list.delegate = self
        list.register(CandidateCell.self, forCellWithReuseIdentifier: CandidateCell.id)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.delegate = self
        list.addGestureRecognizer(hold)
        addSubview(list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ next: CandidateState) {
        guard next != state else { return }
        let old = state
        state = next
        list.reloadData()
        list.layoutIfNeeded()
        if old.titles != next.titles && next.selected == nil || old.pages.range != next.pages.range {
            list.setContentOffset(.zero, animated: false)
        }
        if let selected = next.selected, next.pages.range.contains(selected) {
            let row = selected - next.pages.first + (isGrid || !next.pages.hasPrevious ? 0 : 1)
            list.scrollToItem(at: IndexPath(item: row, section: 0), at: isGrid ? .centeredVertically : .centeredHorizontally,
                              animated: old.titles == next.titles)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard list.frame != bounds else { return }
        list.frame = bounds
        flow.invalidateLayout()
    }

    private func candidate(at gesture: UIGestureRecognizer) -> Int? {
        guard let path = list.indexPathForItem(at: gesture.location(in: list)), case .candidate(let index) = item(path.item) else { return nil }
        return index
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture.view === list else { return super.gestureRecognizerShouldBegin(gesture) }
        return candidate(at: gesture).map { canHold?($0) ?? false } ?? false
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began, let index = candidate(at: gesture) { onHold?(index) }
    }

    /// 帯では、前後のページへ移るボタンも候補と一緒に並べる。一覧では下の段に置く。
    private func item(_ row: Int) -> Item {
        let pages = state.pages
        if isGrid { return .candidate(pages.first + row) }
        let index = row - (pages.hasPrevious ? 1 : 0)
        if index < 0 { return .previous }
        return index < pages.range.count ? .candidate(pages.first + index) : .next
    }

    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let pages = state.pages
        return pages.range.count + (isGrid ? 0 : (pages.hasPrevious ? 1 : 0) + (pages.hasNext ? 1 : 0))
    }

    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: CandidateCell.id, for: path) as! CandidateCell
        switch item(path.item) {
        case .previous: cell.show("‹ 前", isSelected: false, isAction: true, inGrid: false, hasLine: false)
        case .next: cell.show("続き ›", isSelected: false, isAction: true, inGrid: false, hasLine: false)
        case .candidate(let index):
            cell.show(state.titles[index], isSelected: index == state.selected, isAction: false, inGrid: isGrid,
                      hasLine: !isGrid && index + 1 < state.pages.range.upperBound)
        }
        return cell
    }

    func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
        switch item(path.item) {
        case .previous: onTurn?(-1)
        case .next: onTurn?(1)
        case .candidate(let index): onChoose?(index)
        }
    }

    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt path: IndexPath) -> CGSize {
        if isGrid {
            let width = max(1, bounds.width - 12), columns = max(1, ((width + 6) / 84).rounded(.down))
            return CGSize(width: ((width - 6 * (columns - 1)) / columns).rounded(.down), height: 38)
        }
        let height = max(1, min(34, bounds.height))
        guard case .candidate(let index) = item(path.item) else { return CGSize(width: 62, height: height) }
        let text = (state.titles[index] as NSString).size(withAttributes: [.font: Self.font]).width
        return CGSize(width: min(max(34, text.rounded(.up) + 22), max(34, bounds.width - 24)), height: height)
    }
}

/// すべての候補を、盤面の場所に格子で並べる。
final class CandidatePanel: UIView {
    var onClose: (() -> Void)?
    let list = CandidateList(isGrid: true)

    private let previousButton = UIButton(type: .system), nextButton = UIButton(type: .system), close = UIButton(type: .system)
    private let range = UILabel()
    private let meaning = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        previousButton.setTitle("‹ 前", for: .normal)
        previousButton.accessibilityLabel = "前の候補"
        previousButton.addAction(UIAction { [weak self] _ in self?.list.onTurn?(-1) }, for: .touchUpInside)
        nextButton.setTitle("続き ›", for: .normal)
        nextButton.accessibilityLabel = "続きの候補"
        nextButton.addAction(UIAction { [weak self] _ in self?.list.onTurn?(1) }, for: .touchUpInside)
        close.setTitle("キーボードに戻る", for: .normal)
        close.setTitleColor(.label, for: .normal)
        close.backgroundColor = KeyColors.function
        close.layer.cornerRadius = 6
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        for button in [previousButton, nextButton, close] { button.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold) }
        range.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        range.textAlignment = .center
        range.adjustsFontSizeToFitWidth = true
        meaning.font = .systemFont(ofSize: 12)
        for label in [range, meaning] { label.textColor = .secondaryLabel }
        for part in [list, previousButton, range, nextButton, meaning, close] { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ state: CandidateState, meaning text: String?) {
        list.show(state)
        let pages = state.pages, hasPages = pages.hasPrevious || pages.hasNext
        for part in [previousButton, range, nextButton] { part.isHidden = !hasPages }
        previousButton.isEnabled = pages.hasPrevious
        nextButton.isEnabled = pages.hasNext
        range.text = "\(pages.first + 1)–\(pages.range.upperBound) / \(pages.total)"
        meaning.text = hasPages ? nil : text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bar: CGFloat = 32, y = max(0, bounds.height - bar)
        list.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, y - 4))
        previousButton.frame = CGRect(x: 4, y: y, width: 52, height: bar)
        range.frame = CGRect(x: 56, y: y, width: 92, height: bar)
        nextButton.frame = CGRect(x: 148, y: y, width: 60, height: bar)
        close.frame = CGRect(x: max(0, bounds.width - 140), y: y, width: 134, height: bar)
        meaning.frame = CGRect(x: 10, y: y, width: max(0, bounds.width - 160), height: bar)
    }
}
