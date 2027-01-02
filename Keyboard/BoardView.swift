// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit

private extension CGPoint {
    init(_ p: BoardPoint) { self.init(x: p.x, y: p.y) }
}

private extension BoardPoint {
    init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }
}

extension UIColor {
    convenience init(_ tone: BoardImageTone) { self.init(white: tone.white, alpha: tone.alpha) }
}

enum KeyColors {
    static let character = UIColor.secondarySystemGroupedBackground
    static let function = UIColor.systemGray4
    static let pressed = UIColor.systemGray3
    static let border = UIColor.separator
    static let shadow = UIColor.black.withAlphaComponent(0.25)
    /// 候補。ダークでは、文字のキーの色が地の色に近く、選んでいる候補が沈むので、Android 版と同じ灰色で明るくする。
    static let chosenCandidate = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0x4c / 255, green: 0x4c / 255, blue: 0x52 / 255, alpha: 1) : character.resolvedColor(with: $0) }
    static let candidate = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0x2c / 255, green: 0x2c / 255, blue: 0x2e / 255, alpha: 1) : function.resolvedColor(with: $0) }
}

/// 調整しているもの。
enum BoardEditTarget {
    case board, keys
}

/// フリックガイドの表示状態。
struct FlickGuideState {
    let key: FlickKey
    let letterCase: LetterCase
    let direction: FlickDirection
    let keyRect: CGRect
}

private extension FlickKey {
    /// 触れた瞬間に働き、押し続けると繰り返すキー。
    var actsOnTouch: Bool {
        if case .moveCursor = action { true } else { false }
    }
}

/// 変形した四角形のボタン 1 個。
private final class KeyCapView: UIView {
    var onActivate: (() -> Void)?

    private let label = UILabel()
    private let icon = UIImageView()
    private var key: FlickKey?
    private var letterCase = LetterCase()
    private var direction: FlickDirection?
    private var isSelected = false
    /// 背景画像があるときのキーの濃さ。
    private var imageOpacity: Double?
    /// QWERTY などの詰めた配列か。
    private var isCompact = false
    private var corners: [CGPoint] = []
    private var cornerRadius: CGFloat = 8

    override static var layerClass: AnyClass { CAShapeLayer.self }
    private var shape: CAShapeLayer { layer as! CAShapeLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        shape.shadowOffset = CGSize(width: 0, height: 1)
        shape.shadowRadius = 0
        shape.shadowOpacity = 1
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.baselineAdjustment = .alignCenters
        icon.contentMode = .center
        addSubview(label)
        addSubview(icon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityActivate() -> Bool {
        onActivate?()
        return true
    }

    func configure(key: FlickKey, letterCase: LetterCase, isSelected: Bool, imageOpacity: Double?, isCompact: Bool) {
        guard self.key != key || self.letterCase != letterCase || self.isSelected != isSelected
            || self.imageOpacity != imageOpacity || self.isCompact != isCompact else { return }
        self.imageOpacity = imageOpacity
        self.key = key
        self.letterCase = letterCase
        self.isSelected = isSelected
        self.isCompact = isCompact
        accessibilityLabel = key.name
        accessibilityTraits = key.isEnabled ? .keyboardKey : [.keyboardKey, .notEnabled]
        refresh()
    }

    /// 押している方向。nil なら押していない。
    func setPressed(_ direction: FlickDirection?) {
        guard self.direction != direction else { return }
        self.direction = direction
        refresh()
    }

    /// corners は親 View の座標。
    func place(corners: [CGPoint], center: CGPoint, radius: CGFloat = 8) {
        guard self.corners != corners || self.cornerRadius != radius else { return }
        self.corners = corners
        self.cornerRadius = radius
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = box
        let local = corners.map { CGPoint(x: $0.x - box.minX, y: $0.y - box.minY) }
        shape.path = Self.roundedPath(local, radius: radius)
        shape.shadowPath = shape.path
        // 斜めのボタンでは外接矩形より狭いので、辺の長さから文字の幅を決める
        func side(_ a: Int, _ b: Int) -> CGFloat { hypot(local[a].x - local[b].x, local[a].y - local[b].y) }
        let horizontalInset: CGFloat = radius < 7 ? 3 : 6
        let size = CGSize(width: max(8, min(side(0, 1), side(3, 2)) - horizontalInset), height: max(8, min(side(0, 3), side(1, 2)) - 4))
        let middle = CGPoint(x: center.x - box.minX, y: center.y - box.minY)
        label.bounds.size = size
        label.center = middle
        icon.bounds.size = size
        icon.center = middle
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) { refresh() }
    }

    private static func roundedPath(_ p: [CGPoint], radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (p[3].x + p[0].x) / 2, y: (p[3].y + p[0].y) / 2))
        for i in p.indices { path.addArc(tangent1End: p[i], tangent2End: p[(i + 1) % p.count], radius: radius) }
        path.closeSubpath()
        return path
    }

    private var symbolName: String? {
        switch key?.action {
        case .delete: "delete.left"
        case .moveCursor(let steps): steps < 0 ? "arrow.left" : "arrow.right"
        case .nextKeyboard: "globe"
        case .symbols(.emoji): "face.smiling"
        case .shift where letterCase.isLocked: "capslock.fill"
        case .shift where letterCase.isUpper: "shift.fill"
        case .shift where key?.label == "⇧": "shift"
        default: nil
        }
    }

    private func refresh() {
        guard let key else { return }
        let isCharacter = switch key.action {
        case .kana, .text, .modifyKana, .space: true
        case .shift: !isCompact
        default: false
        }
        let isCommit = key.action == .enter && key.label == "確定"

        let foreground: UIColor = isCommit ? .white : key.isEnabled ? .label : .tertiaryLabel
        let symbol = symbolName
        icon.isHidden = symbol == nil
        label.isHidden = symbol != nil
        if let symbol {
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
            icon.tintColor = foreground
        } else {
            let flicked = direction.flatMap { $0 == .center ? nil : $0 }
            // 弾いている間は入力される文字を見せる。割り当てのない方向なら空にして、何も入らないと分かるようにする
            var text = flicked.map(key.preview) ?? key.label
            if letterCase.isUpper, isCharacter { text = text.uppercased() }
            label.text = text
            let size: CGFloat = flicked != nil ? 28 : isCompact ? (text.count == 1 ? 21 : 14) : (text.count == 1 ? 24 : 16)
            label.font = .systemFont(ofSize: size)
            label.textColor = foreground
        }

        let fill: UIColor
        if isCommit {
            fill = UIColor.tintColor.withAlphaComponent(direction != nil ? 0.65 : 0.88)
        } else {
            let isPressed = direction != nil || key.action == .shift && letterCase.isUpper
            if let imageOpacity {
                fill = UIColor(BoardImageTone.key(isPressed ? .pressed : isCharacter ? .character : .function,
                                                  dark: traitCollection.userInterfaceStyle == .dark, opacity: imageOpacity))
            } else if isPressed {
                fill = KeyColors.pressed
            } else {
                fill = isCharacter ? KeyColors.character : KeyColors.function
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.fillColor = fill.resolvedColor(with: traitCollection).cgColor
        shape.strokeColor = (isSelected ? UIColor.tintColor : KeyColors.border).resolvedColor(with: traitCollection).cgColor
        shape.lineWidth = isSelected ? 2.5 : 0.5
        shape.shadowColor = KeyColors.shadow.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }
}

/// 調整中に重ねる枠線と 9 つのハンドル。四隅と中央は丸、四辺は小さなひし形。
private final class BoardHandlesView: UIView {
    /// 画面の端はシステムのジェスチャーに取られやすく、指も届きにくいので、丸はこれより内側に描く。
    private static let inset: CGFloat = 26

    var shape = BoardShape() { didSet { if shape != oldValue { setNeedsLayout() } } }
    var active: BoardHandle? { didSet { if active != oldValue { setNeedsLayout() } } }

    // 線の形だけを渡す。draw で描くと、指を動かすたびに盤面の大きさの画像 (約 3MB) を作り直し、上限に近づく
    private let lines = CAShapeLayer()
    private let middle = CAShapeLayer()
    private let circles = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for line in [lines, middle, circles] {
            line.fillColor = nil
            line.lineWidth = line === middle ? 1 : 2
            layer.addSublayer(line)
        }
        middle.lineDashPattern = [4, 4]
        circles.strokeColor = UIColor.white.cgColor
        recolor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 丸を描く位置。
    func center(of handle: BoardHandle) -> CGPoint {
        let p = shape.position(of: handle)
        return CGPoint(
            x: min(bounds.width - Self.inset, max(Self.inset, p.x * bounds.width)),
            y: min(bounds.height - Self.inset, max(Self.inset, p.y * bounds.height))
        )
    }

    func nearest(to point: CGPoint) -> BoardHandle {
        func distance(_ handle: BoardHandle) -> CGFloat {
            let c = center(of: handle)
            return hypot(c.x - point.x, c.y - point.y)
        }
        return BoardHandle.allCases.min { distance($0) < distance($1) }!
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePaths()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        recolor()
    }

    private func recolor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tint = tintColor.resolvedColor(with: traitCollection).cgColor
        lines.strokeColor = tint
        middle.strokeColor = tint
        circles.fillColor = tint
        CATransaction.commit()
    }

    private func updatePaths() {
        func point(_ u: Double, _ v: Double) -> CGPoint {
            let p = shape.map(u, v)
            return CGPoint(x: p.x * bounds.width, y: p.y * bounds.height)
        }
        let solid = CGMutablePath(), dashed = CGMutablePath(), round = CGMutablePath()
        let steps = stride(from: 0.0, through: 1.0, by: 0.05)
        for t in [0, 0.5, 1] {
            let path = t == 0.5 ? dashed : solid
            path.addLines(between: steps.map { point($0, t) })
            path.addLines(between: steps.map { point(t, $0) })
        }
        for handle in BoardHandle.allCases {
            // つかんだときは指の外まで広げて、つかめたことが見えるようにする
            let radius: CGFloat = handle == active ? 25 : handle.isEdge ? 12 : 14
            let center = center(of: handle)
            let p = shape.position(of: handle)
            solid.addLines(between: [center, CGPoint(x: p.x * bounds.width, y: p.y * bounds.height)])
            if handle.isEdge {
                round.addLines(between: [CGPoint(x: center.x, y: center.y - radius), CGPoint(x: center.x + radius, y: center.y),
                                         CGPoint(x: center.x, y: center.y + radius), CGPoint(x: center.x - radius, y: center.y)])
                round.closeSubpath()
            } else {
                round.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lines.path = solid
        middle.path = dashed
        circles.path = round
        CATransaction.commit()
    }
}

/// フリック入力の盤面。入力と、位置の調整の両方を受け持つ。
final class BoardView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    /// 2 つ目は、キーの境目の近くを押したときの、隣のキーのかな。
    var onAction: ((KeyAction, NearKana?) -> Void)?
    /// キーを押した瞬間。音や振動を出す。
    var onPress: (() -> Void)?
    /// フリックガイドの表示内容が変わった。nil なら隠す。
    var onFlickGuide: ((FlickGuideState?) -> Void)?
    /// 「変換」か「読み」を押したまま左右に動かした (右が正)。
    var onSlide: ((KeyAction, Int) -> Void)?
    /// ⌫ を滑らせ始めた。
    var onEraseBegan: (() -> Void)?
    /// ⌫ を滑らせて、消す文字数を選んでいる。
    var onErase: ((Int) -> Void)?
    /// ⌫ を滑らせ終えた。選んだ分を消すなら true、取り消しなら false。
    var onEraseEnded: ((Bool) -> Void)?
    var onSelect: ((String?) -> Void)?
    var onEditBegan: (() -> Void)?
    var onEditChanged: ((BoardShape) -> Void)?
    var onEditEnded: (() -> Void)?

    /// 押している指 1 本。途中で配列が切り替わっても、押し始めたときのキーのまま扱う。
    private final class Press {
        let key: FlickKey
        let start: CGPoint
        /// 境目の近くを押したときの、隣のキー。
        let neighbor: (key: FlickKey, weight: Double)?
        var direction = FlickDirection.center
        /// 空白キーか「読み」を滑らせているときの、次に数え始める位置。
        var slide: CGFloat?
        /// ⌫ を滑らせているときの幅の数え方と、選んでいる文字数。
        var erase: (slide: EraseSlide, count: Int)?
        /// 押し続けて、くり返しが始まった。
        var isRepeating = false
        var timer: Timer?

        init(key: FlickKey, start: CGPoint, neighbor: (key: FlickKey, weight: Double)?) {
            self.key = key
            self.start = start
            self.neighbor = neighbor
        }
    }

    private struct Drag {
        enum Target {
            case handle(BoardHandle)
            case key(FlickKey)
        }

        let touch: UITouch
        let target: Target
        let start: CGPoint
        /// 指とつかんだものの中心のずれ。つかんだ瞬間に飛ばないようにする。
        let offset: CGPoint
        /// つかんだときの形。
        let origin: BoardShape
        /// 四辺のハンドルを横に動かしているか。動かし始めの向きで決め、曲げるのと滑らせるのを混ぜない。
        var isHorizontal = false
        var moved = false
    }

    private var keys: [FlickKey] = []
    private var shape = BoardShape()
    private var letterCase = LetterCase()
    private var isCompact = false
    private var editTarget: BoardEditTarget?
    private var geometry: BoardGeometry?
    private var geometrySize = CGSize.zero
    private var caps: [String: KeyCapView] = [:]
    private var presses: [UITouch: Press] = [:]
    private weak var guidePress: Press?
    private var drag: Drag?
    private let handles = BoardHandlesView()
    private let eraseTrack = EraseTrack()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(keys: [FlickKey], shape: BoardShape, letterCase: LetterCase, editTarget: BoardEditTarget?, selectedSlot: String?, imageOpacity: Double?, isCompact: Bool = false) {
        if self.editTarget != editTarget {
            cancelTouches()
            self.editTarget = editTarget
            showHandles(editTarget == .board)
        }
        let activeSlots = Set(keys.map(\.slot))
        for (slot, cap) in caps where !activeSlots.contains(slot) {
            cap.removeFromSuperview()
            caps.removeValue(forKey: slot)
        }
        if self.shape != shape || self.isCompact != isCompact
            || self.keys.map(\.slot) != keys.map(\.slot)
            || self.keys.map(\.rect) != keys.map(\.rect) { geometry = nil }
        self.keys = keys
        self.shape = shape
        self.letterCase = letterCase
        self.isCompact = isCompact
        if editTarget != nil || isCompact { hideGuide() }
        handles.shape = shape
        for key in keys {
            let cap = caps[key.slot] ?? {
                let cap = KeyCapView()
                caps[key.slot] = cap
                addSubview(cap)
                if handles.superview != nil { bringSubviewToFront(handles) }
                return cap
            }()
            cap.onActivate = { [weak self] in self?.onAction?(key.action, nil) }
            cap.configure(key: key, letterCase: letterCase, isSelected: key.slot == selectedSlot,
                          imageOpacity: imageOpacity, isCompact: isCompact)
        }
        setNeedsLayout()
    }

    /// 調整中だけ画面に入れる。
    private func showHandles(_ show: Bool) {
        if show { addSubview(handles) } else { handles.removeFromSuperview() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        handles.frame = bounds
        guard bounds.width > 0, bounds.height > 0, geometry == nil || geometrySize != bounds.size else { return }
        let next = BoardGeometry(shape: shape, slots: keys.map { ($0.slot, $0.rect) },
                                 width: Double(bounds.width), height: Double(bounds.height), gap: isCompact ? 3 : 6)
        geometry = next
        geometrySize = bounds.size
        let radius: CGFloat = isCompact ? 5 : 8
        for key in next.keys {
            caps[key.slot]?.place(corners: key.corners.map { CGPoint($0) }, center: CGPoint(key.center), radius: radius)
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { cancelTouches() }
    }

    private func key(at point: CGPoint) -> FlickKey? {
        guard let slot = geometry?.slot(at: BoardPoint(point)) else { return nil }
        return keys.first { $0.slot == slot }
    }

    /// かなのキーどうしの境目の近くなら、隣のキー。
    private func neighbor(of key: FlickKey, at point: CGPoint) -> (key: FlickKey, weight: Double)? {
        let kana = keys.filter(\.isKana)
        guard key.isKana, let near = geometry?.neighbor(of: key.slot, at: BoardPoint(point), among: Set(kana.map(\.slot))),
              let found = kana.first(where: { $0.slot == near.slot }) else { return nil }
        return (found, near.weight)
    }

    // MARK: - タッチ

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            if editTarget != nil {
                if drag == nil { beginDrag(touch, at: point) }
            } else if presses.values.contains(where: { $0.erase != nil }) {
                continue // 消す範囲を選んでいる間に欄を変えると、範囲がずれる
            } else if let key = key(at: point) {
                // 両手で速く打つと次の指が先に触れる。打った順に入るよう、前の指をここで確定する
                finishEarlierPresses()
                beginPress(touch, key: key, at: point)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            if drag?.touch === touch {
                continueDrag(to: point)
            } else if let press = presses[touch] {
                if press.key.action == .space || press.key.action == .editReading {
                    slideCursor(press, to: point.x)
                } else if press.key.action == .delete {
                    slideErase(press, to: point.x)
                } else if !press.key.flicks.isEmpty {
                    let next = FlickDirection(dx: Double(point.x - press.start.x), dy: Double(point.y - press.start.y))
                    if press.direction != next {
                        press.direction = next
                        caps[press.key.slot]?.setPressed(next)
                        if press === guidePress { notifyGuide(for: press) }
                    }
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if drag?.touch === touch {
                endDrag()
            } else {
                finishPress(touch, at: touch.location(in: self))
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if drag?.touch === touch { endDrag() }
            if let press = presses.removeValue(forKey: touch) { cancel(press) }
        }
    }

    private func cancelTouches() {
        if drag != nil { endDrag() }
        let active = presses.values
        presses = [:]
        active.forEach(cancel)
    }

    // MARK: - 入力

    private func beginPress(_ touch: UITouch, key: FlickKey, at point: CGPoint) {
        let press = Press(key: key, start: point, neighbor: neighbor(of: key, at: point))
        presses[touch] = press
        caps[key.slot]?.setPressed(.center)
        if !key.flicks.isEmpty {
            guidePress = press
            notifyGuide(for: press)
        } else {
            hideGuide()
        }
        onPress?()
        switch key.action {
        case .delete, .moveCursor:
            // ⌫ は滑らせるかもしれないので、離すか、押し続けるまで待つ
            if key.actsOnTouch { onAction?(key.action, nil) }
            schedule(press, after: 0.45) { [weak self, weak press] in
                guard let self, let press else { return }
                self.repeatAction(press, count: 0)
            }
        default:
            break
        }
    }

    private func finishPress(_ touch: UITouch, at point: CGPoint) {
        guard let press = presses.removeValue(forKey: touch) else { return }
        release(press)
        switch press.key.action {
        case .moveCursor:
            break
        case .delete:
            if press.erase != nil { onEraseEnded?(true) } else if !press.isRepeating { onAction?(.delete, nil) }
        case .space:
            if press.slide == nil { onAction?(.space, nil) }
        case .editReading where press.slide != nil:
            break
        case .kana, .text, .modifyKana, .switchLayout:
            let direction: FlickDirection = press.key.flicks.isEmpty
                ? .center
                : FlickDirection(dx: Double(point.x - press.start.x), dy: Double(point.y - press.start.y))
            if let action = press.key.action(for: direction) { onAction?(action, press.neighbor.flatMap { $0.key.nearKana(for: direction, weight: $0.weight) }) }
        default:
            // 押し間違えたら、ボタンの外で離せば取り消せる
            if key(at: point)?.slot == press.key.slot { onAction?(press.key.action, nil) }
        }
    }

    private func finishEarlierPresses() {
        for (touch, press) in presses
            where !press.key.actsOnTouch && !press.isRepeating && press.slide == nil && press.erase == nil {
            finishPress(touch, at: touch.location(in: self))
        }
    }

    private func release(_ press: Press) {
        press.timer?.invalidate()
        press.timer = nil
        caps[press.key.slot]?.setPressed(nil)
        if press === guidePress { hideGuide() }
        if press.erase != nil { eraseTrack.removeFromSuperview() }
    }

    private func notifyGuide(for press: Press) {
        guard let cap = caps[press.key.slot] else {
            hideGuide()
            return
        }
        onFlickGuide?(FlickGuideState(key: press.key, letterCase: letterCase, direction: press.direction, keyRect: cap.frame))
    }

    private func hideGuide() {
        guidePress = nil
        onFlickGuide?(nil)
    }

    /// 働かせずに終える。
    private func cancel(_ press: Press) {
        release(press)
        if press.erase != nil { onEraseEnded?(false) }
    }

    private func repeatAction(_ press: Press, count: Int) {
        press.isRepeating = true
        onAction?(press.key.action, nil)
        schedule(press, after: count < 12 ? 0.09 : 0.045) { [weak self, weak press] in
            guard let self, let press else { return }
            self.repeatAction(press, count: count + 1)
        }
    }

    private func schedule(_ press: Press, after interval: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        press.timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: false) { _ in MainActor.assumeIsolated { body() } }
        press.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// 少し動かしただけのタップと区別してから、一定の幅ごとに 1 つ進める。
    private func slideCursor(_ press: Press, to x: CGFloat) {
        let step: CGFloat = 16
        if press.slide == nil {
            guard abs(x - press.start.x) >= step * 1.25 else { return }
            press.slide = press.start.x
        }
        let steps = Int((x - press.slide!) / step)
        guard steps != 0 else { return }
        press.slide! += CGFloat(steps) * step
        onSlide?(press.key.action, steps)
    }

    /// 指の位置に合わせて、消す文字数を選ぶ。右へ戻すと減り、0 で離せば何も消さない。
    private func slideErase(_ press: Press, to x: CGFloat) {
        guard !press.isRepeating, let cap = caps[press.key.slot] else { return }
        let slide = press.erase?.slide ?? EraseSlide(start: Double(press.start.x))
        let count = slide.count(at: Double(x))
        if press.erase == nil {
            guard count > 0 else { return }
            press.timer?.invalidate()
            press.timer = nil
            addSubview(eraseTrack)
        }
        let isFirst = press.erase == nil, isChanged = press.erase?.count != count
        press.erase = (slide, count)
        eraseTrack.show(slide, key: cap.frame, x: x)
        if isFirst { onEraseBegan?() }
        if isChanged { onErase?(count) }
    }

    // MARK: - 位置の調整

    private func beginDrag(_ touch: UITouch, at point: CGPoint) {
        guard let geometry else { return }
        switch editTarget {
        case .board:
            // 丸に正確に触れなくても、一番近い丸をつかむ
            let handle = handles.nearest(to: point)
            let p = shape.position(of: handle)
            handles.active = handle
            drag = Drag(touch: touch, target: .handle(handle), start: point,
                        offset: CGPoint(x: p.x * bounds.width - point.x, y: p.y * bounds.height - point.y), origin: shape)
        case .keys:
            guard let key = key(at: point), let center = geometry.keys.first(where: { $0.slot == key.slot })?.center else {
                onSelect?(nil)
                return
            }
            onSelect?(key.slot)
            drag = Drag(touch: touch, target: .key(key), start: point,
                        offset: CGPoint(x: center.x - point.x, y: center.y - point.y), origin: shape)
        case nil:
            break
        }
    }

    private func continueDrag(to point: CGPoint) {
        guard var current = drag, bounds.width > 0, bounds.height > 0 else { return }
        if !current.moved {
            // 選ぶだけのタップで位置がずれないようにする
            let dx = abs(point.x - current.start.x), dy = abs(point.y - current.start.y)
            var slack: CGFloat = 4
            if case .handle(let handle) = current.target, handle.isEdge { slack = 8 } // 向きを見分けられるまで待つ
            guard hypot(dx, dy) >= slack else { return }
            current.moved = true
            current.isHorizontal = dx > dy
            drag = current
            onEditBegan?()
        }
        var point = point
        if case .handle(let handle) = current.target, handle.isEdge {
            if current.isHorizontal { point.y = current.start.y } else { point.x = current.start.x }
        }
        let target = BoardPoint(
            Double((point.x + current.offset.x) / bounds.width),
            Double((point.y + current.offset.y) / bounds.height)
        )
        var next = shape
        switch current.target {
        case .handle(let handle):
            // 辺は片方の端が縁で止まることがある。引き返したら元の形に戻るよう、つかんだときの形から動かす
            if handle.isEdge { next = current.origin }
            next.move(handle, to: target)
        case .key(let key): next.moveKey(key.slot, base: key.rect, to: target)
        }
        onEditChanged?(next)
    }

    private func endDrag() {
        let moved = drag?.moved == true
        drag = nil
        handles.active = nil
        if moved { onEditEnded?() }
    }
}
