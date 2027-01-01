// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

/// キーボード全体の後ろに敷く画像。今の向きの 1 枚だけを持ち、残りのメモリが少なければ出さない。
final class BackgroundView: UIView {
    /// 画像を出しているときのキーの濃さ。出していなければ nil。
    private(set) var keyOpacity: Double?
    /// 画像は選ばれているのに、メモリが足りずに出せなかった。
    private(set) var isShort = false

    private static let store = SharedFolder.group?.images ?? .own

    private let picture = UIImageView()
    private let veil = UIView()
    private var shown: (style: BoardImageStyle, landscape: Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        picture.contentMode = .scaleAspectFill
        veil.backgroundColor = UIColor { UIColor(BoardImageTone.veil(dark: $0.userInterfaceStyle == .dark)) }
        addSubview(picture)
        addSubview(veil)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(landscape: Bool, availableBytes: Int) {
        guard let style = Self.store.style() else {
            clear()
            return
        }
        if let shown, shown.style.id == style.id, shown.landscape == landscape {
            self.shown = (style, landscape)
            keyOpacity = style.keyOpacity
            return
        }
        clear() // 2 枚を同時に持たない
        guard let loaded = Self.store.load(style, landscape: landscape, availableBytes: availableBytes) else {
            isShort = true
            return
        }
        picture.image = UIImage(cgImage: loaded.image)
        shown = (style, landscape)
        keyOpacity = style.keyOpacity
        isHidden = false
    }

    func clear() {
        picture.image = nil
        shown = nil
        keyOpacity = nil
        isShort = false
        isHidden = true
    }

    /// アプリがクリップボードに置いた画像を受け取る。フルアクセスがないと読めない。
    static func receive() {
        let type = BoardImageStore.packageType
        guard UIPasteboard.general.contains(pasteboardTypes: [type]),
              let data = UIPasteboard.general.data(forPasteboardType: type) else { return }
        // 壊れていたら前の画像のまま
        try? BoardImageStore.own.install(package: data)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        veil.frame = bounds
    }
}
