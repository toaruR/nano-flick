// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

/// キー押下時に四方スワイプ時の文字を十字ポップアップ表示するオーバーレイ。
/// メモリ上限の厳しいキーボード拡張のため、drawRect ではなく再利用する CAShapeLayer タイルで描く。
final class FlickGuideView: UIView {
    /// 下のキーに馴染ませるための濃さ。
    private enum Blend {
        /// 背景画像がないときのタイルの不透明度。
        static let tile: CGFloat = 0.95
        /// 選択中のタイルで、キーの色に重ねるアクセント色の割合。
        static let accent: CGFloat = 0.32
        static let accentBorder: CGFloat = 0.55
        /// 選択中でないタイルで、キーの色に重ねる「押したキーの灰色」の割合。白や黒の地が浮くのを和らげる。
        static let neutral: CGFloat = 0.45
        /// 背景画像があるときの、選択中のタイルの不透明度。ほかのタイルは周りのキーと同じ濃さにする。
        static let accentOnImage: CGFloat = 0.85
    }

    private final class TileView: UIView {
        private let label = UILabel()
        private var isSelected = false
        /// 背景画像があるときのキーの濃さ。
        private var imageOpacity: Double?

        override static var layerClass: AnyClass { CAShapeLayer.self }
        private var shape: CAShapeLayer { layer as! CAShapeLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isHidden = true
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.55
            label.baselineAdjustment = .alignCenters
            addSubview(label)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func apply(text: String, frame rect: CGRect, selected: Bool, imageOpacity: Double?) {
            self.isSelected = selected
            self.imageOpacity = imageOpacity
            isHidden = false

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frame = rect
            let path = UIBezierPath(roundedRect: bounds, cornerRadius: FlickGuideView.cornerRadius).cgPath
            shape.path = path
            shape.shadowPath = path
            label.frame = bounds.insetBy(dx: 3, dy: 2)
            label.text = text
            let fontSize: CGFloat = text.count <= 1 ? (selected ? 23 : 19) : (selected ? 14 : 13)
            label.font = selected ? .boldSystemFont(ofSize: fontSize) : .systemFont(ofSize: fontSize)
            updateColors()
            CATransaction.commit()
        }

        func updateColors() {
            let base = KeyColors.character.resolvedColor(with: traitCollection)
            let accent = tintColor.resolvedColor(with: traitCollection)
            let fill: UIColor
            if let imageOpacity {
                // 写真の上では、周りのキーと同じ色と濃さにする
                let key = UIColor(BoardImageTone.key(.character, dark: traitCollection.userInterfaceStyle == .dark, opacity: imageOpacity))
                fill = isSelected ? Self.overlay(accent, on: key, amount: Blend.accent).withAlphaComponent(Blend.accentOnImage) : key
            } else {
                let color = isSelected
                    ? Self.overlay(accent, on: base, amount: Blend.accent)
                    : Self.overlay(KeyColors.pressed.resolvedColor(with: traitCollection), on: base, amount: Blend.neutral)
                fill = color.withAlphaComponent(Blend.tile)
            }
            let border = isSelected ? accent.withAlphaComponent(Blend.accentBorder) : KeyColors.border.resolvedColor(with: traitCollection)
            shape.fillColor = fill.cgColor
            shape.strokeColor = border.cgColor
            shape.lineWidth = isSelected ? 1.25 : 0.75
            // 影は半透明の地を通して見えるので、写真の上では影もキーとそろえる
            let isOnImage = imageOpacity != nil
            shape.shadowColor = UIColor.black.cgColor
            shape.shadowOffset = CGSize(width: 0, height: isOnImage ? 1 : 1.5)
            shape.shadowRadius = isOnImage ? 0 : 2
            shape.shadowOpacity = isOnImage ? 0.25 : 0.18
            label.textColor = .label
        }

        /// base に color を amount の割合で重ねた色。
        private static func overlay(_ color: UIColor, on base: UIColor, amount: CGFloat) -> UIColor {
            var (r0, g0, b0, a0): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            guard base.getRed(&r0, green: &g0, blue: &b0, alpha: &a0),
                  color.getRed(&r1, green: &g1, blue: &b1, alpha: &a1) else { return base }
            return UIColor(red: r0 + (r1 - r0) * amount, green: g0 + (g1 - g0) * amount, blue: b0 + (b1 - b0) * amount, alpha: 1)
        }

        override func tintColorDidChange() {
            super.tintColorDidChange()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            updateColors()
            CATransaction.commit()
        }

        override func traitCollectionDidChange(_ previous: UITraitCollection?) {
            super.traitCollectionDidChange(previous)
            if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                updateColors()
                CATransaction.commit()
            }
        }
    }

    private static let cornerRadius: CGFloat = 8

    /// タイルの下になる View。タイルの形にくり抜いて、下のキーや候補の文字が透けて二重に見えないようにする。
    var coveredViews: [UIView] = []
    private var tileViews: [FlickDirection: TileView] = [:]
    private var currentLabels: [FlickDirection: String] = [:]
    private var currentDirection: FlickDirection = .center
    private var currentAnchor = CGPoint.zero
    private var currentKeySize = CGSize.zero
    private var currentImageOpacity: Double?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        isHidden = true
        for direction in FlickDirection.allCases {
            let tile = TileView()
            tileViews[direction] = tile
            addSubview(tile)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(labels: [FlickDirection: String], direction: FlickDirection, anchor: CGPoint, keySize: CGSize, imageOpacity: Double?) {
        guard !labels.isEmpty else {
            hide()
            return
        }
        currentLabels = labels
        currentDirection = direction
        currentAnchor = anchor
        currentKeySize = keySize
        currentImageOpacity = imageOpacity
        isHidden = false
        render()
    }

    func hide() {
        guard !isHidden || !currentLabels.isEmpty else { return }
        currentLabels = [:]
        isHidden = true
        for tile in tileViews.values { tile.isHidden = true }
        cutOut([])
    }

    /// coveredViews から rects (自分の座標) の部分をくり抜く。空なら元に戻す。
    private func cutOut(_ rects: [CGRect]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in coveredViews {
            let holes = rects.map { convert($0, to: view) }.filter { $0.intersects(view.bounds) }
            guard !holes.isEmpty else {
                view.layer.mask = nil
                continue
            }
            let path = CGMutablePath()
            // 枠の外に出た影などは残す
            path.addRect(view.bounds.insetBy(dx: -50, dy: -50))
            for hole in holes {
                path.addPath(UIBezierPath(roundedRect: hole, cornerRadius: Self.cornerRadius).cgPath)
            }
            let mask = view.layer.mask as? CAShapeLayer ?? CAShapeLayer()
            mask.fillRule = .evenOdd
            mask.path = path
            view.layer.mask = mask
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !isHidden && !currentLabels.isEmpty { render() }
    }

    private func render() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let tiles = FlickGuide.layout(
            labels: currentLabels,
            anchor: BoardPoint(Double(currentAnchor.x), Double(currentAnchor.y)),
            keyWidth: Double(currentKeySize.width),
            keyHeight: Double(currentKeySize.height),
            bounds: BoardRect(0, 0, Double(bounds.width), Double(bounds.height))
        )
        var shown = Set<FlickDirection>()
        var selectedView: TileView?
        var rects: [CGRect] = []
        for tile in tiles {
            guard let view = tileViews[tile.direction] else { continue }
            let isSelected = tile.direction == currentDirection
            let expand: CGFloat = isSelected ? 2 : 0
            let rect = CGRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height)
                .insetBy(dx: -expand, dy: -expand)
            view.apply(text: tile.label, frame: rect, selected: isSelected, imageOpacity: currentImageOpacity)
            rects.append(rect)
            shown.insert(tile.direction)
            if isSelected { selectedView = view }
        }
        for (direction, view) in tileViews where !shown.contains(direction) {
            view.isHidden = true
        }
        if let selectedView { bringSubviewToFront(selectedView) }
        cutOut(rects)
    }
}
