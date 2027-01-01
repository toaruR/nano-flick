// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

/// ⌫ を滑らせている間、候補の帯の代わりに出す。消える文字に取り消し線を引く。
/// 入力欄では、選んだ分がその場で消える。どの文字を消すかは、ここで見せる。
final class EraseBar: UIView {
    private let kept = UILabel(), struck = UILabel(), cursor = UIView()
    private static let margin: CGFloat = 16
    /// 残る文のうち、少なくとも見せておく幅。
    private static let lead: CGFloat = 60
    /// 残る文は長いことがあるので、帯に入る分だけを描く。
    private static let keptLength = 60

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isHidden = true
        kept.font = .systemFont(ofSize: 20)
        cursor.backgroundColor = .systemBlue
        cursor.layer.cornerRadius = 1
        for part in [kept, struck, cursor] { addSubview(part) }
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// `text` の末尾の `count` 文字を消す。
    func show(_ text: String, count: Int) {
        func line(_ text: some StringProtocol) -> String { String(text.map { $0.isNewline ? "⏎" : $0 }) }
        kept.text = line(text.dropLast(count).suffix(Self.keptLength))
        struck.attributedText = NSAttributedString(string: line(text.suffix(count)), attributes: [
            .font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.secondaryLabel,
            .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: UIColor.systemRed,
        ])
        accessibilityLabel = "削除する範囲、\(text.suffix(count))"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let keptWidth = kept.intrinsicContentSize.width, struckWidth = struck.intrinsicContentSize.width
        // 入りきらなければ末尾を右端に合わせる。消す範囲が長いときは、その始まりを見せる
        let right = bounds.width - Self.margin - struckWidth
        let x = min(Self.margin + keptWidth, max(Self.margin + Self.lead, right))
        kept.frame = CGRect(x: x - keptWidth, y: 0, width: keptWidth, height: bounds.height)
        struck.frame = CGRect(x: x + 2, y: 0, width: max(0, min(struckWidth, bounds.width - x - 2)), height: bounds.height)
        cursor.frame = CGRect(x: x, y: bounds.height / 2 - 13, width: 2, height: 26)
    }
}

/// ⌫ を滑らせている間、キーの段に重ねる目盛り。つまみが指についてくる。
final class EraseTrack: UIView {
    private let chosen = UIView(), knob = UIImageView()
    private let ticks = CAShapeLayer()
    private static let knobWidth: CGFloat = 48

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.cornerRadius = 8
        backgroundColor = .systemGray4
        ticks.fillColor = nil
        ticks.lineWidth = 1.5
        knob.image = UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
        knob.contentMode = .center
        knob.tintColor = .white
        knob.layer.cornerRadius = 8
        addSubview(chosen)
        layer.addSublayer(ticks)
        addSubview(knob)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `key` は ⌫ の枠、`x` は指の位置。どちらも盤面の座標。
    func show(_ slide: EraseSlide, key: CGRect, x: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = CGRect(x: 0, y: key.minY, width: key.maxX, height: key.height)
        let half = Self.knobWidth / 2
        let center = max(half, min(bounds.width - half, key.midX + x - CGFloat(slide.start)))
        knob.backgroundColor = tintColor
        knob.frame = CGRect(x: center - half, y: 0, width: Self.knobWidth, height: bounds.height)
        chosen.backgroundColor = tintColor.withAlphaComponent(0.3)
        chosen.frame = CGRect(x: center, y: 0, width: max(0, bounds.width - center), height: bounds.height)
        // つまみが目盛りに届くと 1 文字増える
        let path = CGMutablePath()
        var tick = key.midX - CGFloat(EraseSlide.slack), index = 0
        while tick > 4 {
            let length: CGFloat = index % 5 == 4 ? 16 : 8
            path.move(to: CGPoint(x: tick, y: bounds.midY - length / 2))
            path.addLine(to: CGPoint(x: tick, y: bounds.midY + length / 2))
            tick -= CGFloat(slide.step)
            index += 1
        }
        ticks.path = path
        ticks.strokeColor = UIColor.secondaryLabel.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }
}
