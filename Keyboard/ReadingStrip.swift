// SPDX-License-Identifier: MIT

import UIKit

/// 読みを直している間、候補の帯に出す読み。たたくか、なぞった位置にカーソルを置く。
/// 入力欄の未確定をたたいても、iOS はその位置をキーボードに知らせないので、ここで選ぶ。
final class ReadingStrip: UIView {
    var onCaret: ((Int) -> Void)?

    private let label = UILabel()
    private let cursor = UIView()
    private var text = ""
    private var caret = 0
    /// 文字と文字の間の横の位置。
    private var gaps: [CGFloat] = [0]
    /// 長い読みを、カーソルが見えるように左へ送る量。
    private var scroll: CGFloat = 0
    private static let margin: CGFloat = 16

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        label.font = .systemFont(ofSize: 22)
        cursor.backgroundColor = .systemBlue
        cursor.layer.cornerRadius = 1
        addSubview(label)
        addSubview(cursor)
        isAccessibilityElement = true
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, caret: Int) {
        if text != self.text {
            self.text = text
            label.text = text
            let font = UIFont.systemFont(ofSize: 22)
            gaps = (0...text.count).map { (String(text.prefix($0)) as NSString).size(withAttributes: [.font: font]).width }
        }
        self.caret = min(caret, text.count)
        accessibilityLabel = "読み、\(text)"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x = gaps[caret], room = max(1, bounds.width - Self.margin * 2)
        scroll = min(max(scroll, x - room), x)
        scroll = min(scroll, max(0, gaps[gaps.count - 1] - room))
        label.frame = CGRect(x: Self.margin - scroll, y: 0, width: gaps[gaps.count - 1] + 4, height: bounds.height)
        cursor.frame = CGRect(x: Self.margin - scroll + x - 1, y: bounds.height / 2 - 14, width: 2, height: 28)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { move(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { move(touches) }

    private func move(_ touches: Set<UITouch>) {
        guard let touch = touches.first else { return }
        let x = touch.location(in: self).x - Self.margin + scroll
        let nearest = gaps.indices.min { abs(gaps[$0] - x) < abs(gaps[$1] - x) } ?? 0
        if nearest != caret { onCaret?(nearest) }
    }
}
