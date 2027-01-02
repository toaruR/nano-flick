// SPDX-License-Identifier: MIT

import NanoEngine
import NanoFlickCore
import UIKit

final class KeyboardViewController: UIInputViewController, TextTarget {
    /// 画面を開き直してもモデルを読み直さないように、プロセスで 1 つだけ持つ。
    private static let engine = NanoEngine()
    private static let dictionaries = Bundle(for: KeyboardViewController.self).bundleURL.appendingPathComponent("Dictionaries")
    private static let model = Bundle(for: KeyboardViewController.self).bundleURL.appendingPathComponent("model")
    /// 隣のキーのかなに替えた読みが語になるかを調べる。
    private static let lexicon = Lexicon(url: model.appendingPathComponent("lexicon.dict"))
    private static let lookup = LookupDictionary(directory: dictionaries, lexicon: lexicon)
    private static let memoryKey = "conversions"
    /// 前に選んだ表記。キーボード自身の領域に保存する。
    private static let memory: ConversionMemory = {
        let memory = ConversionMemory()
        memory.onChange = { UserDefaults.standard.set($0, forKey: KeyboardViewController.memoryKey) }
        return memory
    }()
    private static let linksKey = "links"
    /// 続けて確定したもののつながり。続きの予測に使う。
    private static let links: PhraseLinks = {
        let links = PhraseLinks()
        links.onChange = { UserDefaults.standard.set($0, forKey: KeyboardViewController.linksKey) }
        return links
    }()
    private static let barHeight = CGFloat(KeyboardSize.bar)

    private let board = BoardView()
    private let flickGuide = FlickGuideView()
    private let bar = CandidateBar()
    private let adjustBar = AdjustBar()
    private let lockBar = LockBar()
    private let eraseBar = EraseBar()
    private let forgetBar = ForgetBar()
    /// 長押しして、学習から消すか尋ねている候補。
    private var forgetting: LearnedCandidate?
    private let panel = CandidatePanel()
    private let symbols = SymbolPanel()
    private var symbolKind: SymbolKind?
    private var candidates = CandidateState()
    private var isExpanded = false
    private let background = BackgroundView()
    /// メモリが足りずに出せなかった背景画像を、あとで出し直す。
    private var backgroundRetry: Timer?
    private var backgroundRetryDelay = KeyboardViewController.firstBackgroundRetry
    private static let firstBackgroundRetry: TimeInterval = 1
    private var layout = LayoutId.kana
    private var letterCase = LetterCase()
    private var qwertyNumberShift = false

    // 盤面の調整。形は縦と横で別に、キーボード自身の領域に保存する
    private var isLandscape = false
    private let slots = ShapeSlots()
    private var shape = BoardShape()
    private var adjusting: BoardEditTarget? { didSet { if adjusting != oldValue { updateHeight() } } }
    private var selectedSlot: String?
    private var undoStack: [BoardShape] = []
    /// 高さを引き始めたときの、指からキーボードの下端までの距離と、高さの倍率。
    private var heightDrag: (distance: CGFloat, scale: Double)?
    /// 調整がロックされているときに、調整のボタンを押した。
    private var isShowingLock = false
    private static let preparing = "変換を準備中"
    private var engineState = KeyboardViewController.preparing
    private var height: NSLayoutConstraint?
    private var watch: Timer?
    private var settings = KeyboardSettings.load()
    private lazy var haptics = UIImpactFeedbackGenerator(style: .light)
    /// 「移動」で引き始めたときの、指の位置と形。
    private var moveDrag: (start: CGPoint, shape: BoardShape)?

    private lazy var composer: Composer = Composer(target: self, converter: .init(
        start: { [weak self] request in
            Self.engine.convert(id: request.id, context: request.context, reading: request.reading) { results in
                DispatchQueue.main.async {
                    guard let composer = self?.composer else { return }
                    composer.whenQuiet { composer.receive(results, for: request.id) }
                }
            }
        },
        wait: { Self.engine.convertNow(id: $0.id, context: $0.context, reading: $0.reading) }
    ), editor: Self.engine, lookup: Self.lookup, lexicon: Self.lexicon, memory: Self.memory, links: Self.links)

    // MARK: - 画面

    override func viewDidLoad() {
        super.viewDidLoad()
        // 四辺を制約で留めた中身がひとつもないと、iOS は高さの指定を無視する
        let anchor = UIView()
        anchor.isUserInteractionEnabled = false
        anchor.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(anchor)
        NSLayoutConstraint.activate([
            anchor.topAnchor.constraint(equalTo: view.topAnchor), anchor.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            anchor.leadingAnchor.constraint(equalTo: view.leadingAnchor), anchor.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        for part in [background, bar, adjustBar, lockBar, eraseBar, forgetBar, board, panel, symbols, flickGuide] { view.addSubview(part) }
        flickGuide.coveredViews = [bar, board]
        board.onAction = { [weak self] in self?.perform($0, near: $1) }
        board.onPress = { [weak self] in
            self?.giveFeedback()
            self?.stopForgetting()
        }
        board.onFlickGuide = { [weak self] in self?.updateFlickGuide($0) }
        board.onSlide = { [weak self] action, steps in
            self?.composer.whenQuiet {
                if action == .editReading {
                    self?.composer.moveReadingCaret(by: steps)
                } else {
                    self?.composer.moveClause(by: steps)
                }
                self?.refresh()
            }
        }
        board.onEraseBegan = { [weak self] in
            self?.isShowingLock = false
            self?.composer.whenQuiet { self?.composer.beginErase() }
        }
        board.onErase = { [weak self] count in
            self?.composer.whenQuiet {
                self?.composer.slideErase(to: count)
                self?.refresh()
            }
        }
        board.onEraseEnded = { [weak self] erases in
            self?.composer.whenQuiet {
                self?.composer.endErase(commits: erases)
                self?.refresh()
            }
        }
        connectAdjusting()
        for list in [bar.list, panel.list] {
            list.onChoose = { [weak self] index in
                self?.composer.whenQuiet {
                    self?.isExpanded = false
                    self?.composer.choose(index)
                    self?.refresh()
                }
            }
            list.canHold = { [weak self] in self?.composer.learned(at: $0) != nil }
            list.onHold = { [weak self] index in
                guard let self, let learned = self.composer.learned(at: index) else { return }
                self.giveFeedback()
                self.forgetting = learned
                self.refresh()
            }
            list.onTurn = { [weak self] pages in
                self?.candidates.pages.turn(by: pages)
                self?.showCandidates()
            }
        }
        forgetBar.onCancel = { [weak self] in self?.stopForgetting() }
        forgetBar.onForget = { [weak self] in
            guard let self, let learned = self.forgetting else { return }
            self.forgetting = nil
            self.composer.whenQuiet { [weak self] in
                self?.composer.forget(learned)
                self?.refresh()
            }
        }
        bar.onExpand = { [weak self] in
            guard let self else { return }
            self.isExpanded.toggle()
            if self.isExpanded { self.composer.loadAll() }
            self.refresh()
        }
        panel.onClose = { [weak self] in
            self?.isExpanded = false
            self?.refresh()
        }
        symbols.onChoose = { [weak self] in self?.enterSymbol($0) }
        symbols.onClose = { [weak self] in
            self?.closeSymbols()
            self?.refresh()
        }
        bar.onReadingCaret = { [weak self] in self?.composer.placeReadingCaret($0) }
        bar.onSlot = { [weak self] slot in
            guard let self else { return }
            self.slots.select(slot)
            self.shape = self.loadShape()
            self.updateHeight()
            self.view.setNeedsLayout()
            self.refresh()
        }
        bar.onDismiss = { [weak self] in self?.perform(.dismiss) }
        composer.onUpdate = { [weak self] in self?.refresh() }

        let model = Self.model.path
        Self.engine.open(model: model, dictionaries: Self.dictionaries.path) { ok in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.engineState = ok ? "" : (Device.canConvert ? "変換を開始できません。かなだけ入力できます" : "この機種では変換を使えません。かなだけ入力できます")
                if ok { self.composer.converterReady() }
                self.showBackground() // モデルを読んだあとの残りで決める
                self.refresh()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isLandscape = screenIsLandscape
        shape = loadShape()
        composer.enterField()
        // 別のアプリで動いているキーボードが覚えた分も使う
        Self.memory.load(UserDefaults.standard.data(forKey: Self.memoryKey))
        Self.links.load(UserDefaults.standard.data(forKey: Self.linksKey))
        settings = KeyboardSettings.load()
        let dictionary = UserDictionary.load()
        if let group = SharedFolder.group {
            read(group)
            if let next = group.dictionary { receiveDictionary(next, replacing: dictionary) }
        } else if hasFullAccess {
            receiveFromApp()
        }
        syncLayoutForSettings()
        composer.dictionary = UserDictionary.load()
        composer.predictsNext = settings.predictsNext
        backgroundRetryDelay = Self.firstBackgroundRetry
        if engineState != Self.preparing { showBackground() }
        updateHeight()
        refresh()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.composer.dropIfLost() else { return }
                self.composer.restoreReading()
                self.composer.releaseMark()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch?.invalidate()
        watch = timer
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        watch?.invalidate()
        watch = nil
        composer.abandon()
        isExpanded = false
        forgetting = nil
        flickGuide.hide()
        closeSymbols()
        stopAdjusting()
        backgroundRetry?.invalidate()
        backgroundRetry = nil
        background.clear()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if isLandscape != screenIsLandscape { turn() }
        updateHeight()
        // 枠が中身より高いとき (調整中など) は下に寄せる
        let content = CGRect(x: 0, y: view.bounds.height - contentHeight, width: view.bounds.width, height: contentHeight)
        background.frame = content
        let area = content.inset(by: UIEdgeInsets(top: 0, left: view.safeAreaInsets.left, bottom: 0, right: view.safeAreaInsets.right))
        bar.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: Self.barHeight)
        adjustBar.frame = bar.frame
        lockBar.frame = bar.frame
        eraseBar.frame = bar.frame
        forgetBar.frame = bar.frame
        panel.frame = CGRect(x: area.minX, y: area.minY + Self.barHeight, width: area.width, height: max(0, area.height - Self.barHeight - 3))
        symbols.frame = panel.frame
        board.frame = CGRect(x: area.minX + 3, y: area.minY + Self.barHeight, width: area.width - 6, height: max(0, area.height - Self.barHeight - 3))
        flickGuide.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: max(0, area.height - 3))
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        Self.engine.releaseCaches()
        closeSymbols()
        background.clear()
        colorBars()
        retryBackgroundLater()
        refresh()
    }

    /// アプリが共有の場所に書いたものを読む。フルアクセスは要らない。背景画像は、出すときに読む。
    private func read(_ group: SharedFolder) {
        if let next = group.settings { settings = next }
        let handledKey = "forget.handled"
        if let request = group.forgetRequest, request != UserDefaults.standard.string(forKey: handledKey) {
            Self.memory.clear()
            Self.links.clear()
            UserDefaults.standard.set(request, forKey: handledKey)
        }
    }

    /// App Group のない署名のとき、アプリがクリップボードに置いたものを受け取る。フルアクセスがないと読めない。
    private func receiveFromApp() {
        let clipboard = UIPasteboard.general
        let types = [BoardImageStore.packageType, KeyboardSettings.packageType, KeyboardSettings.forgetType, UserDictionary.packageType]
        guard types.contains(where: { clipboard.contains(pasteboardTypes: [$0]) }) else { return }
        BackgroundView.receive()
        if let data = clipboard.data(forPasteboardType: KeyboardSettings.packageType),
           let next = try? JSONDecoder().decode(KeyboardSettings.self, from: data) {
            settings = next
            next.save()
        }
        if clipboard.data(forPasteboardType: KeyboardSettings.forgetType) != nil {
            Self.memory.clear()
            Self.links.clear()
        }
        if let data = clipboard.data(forPasteboardType: UserDictionary.packageType),
           let next = try? JSONDecoder().decode(UserDictionary.self, from: data) {
            receiveDictionary(next, replacing: UserDictionary.load())
        }
        clipboard.items = [] // 同じものを読み直さない
    }

    private func receiveDictionary(_ dictionary: UserDictionary, replacing previous: UserDictionary) {
        guard dictionary != previous else { return }
        let kept = Set(dictionary.words)
        Self.memory.forget(previous.words.filter { !kept.contains($0) })
        dictionary.save()
    }

    private func stopForgetting() {
        guard forgetting != nil else { return }
        forgetting = nil
        refresh()
    }

    private func giveFeedback() {
        if settings.clicks { UIDevice.current.playInputClick() }
        if settings.haptics, hasFullAccess { haptics.impactOccurred() }
    }

    private var screenIsLandscape: Bool {
        let screen = view.window?.windowScene?.screen.bounds ?? UIScreen.main.bounds
        return screen.width > screen.height
    }

    /// 画面の向きが変わった。
    private func turn() {
        isLandscape = screenIsLandscape
        shape = loadShape()
        selectedSlot = nil
        undoStack = []
        // 手放したあとなら、空きが戻るのを待って出し直す (retryBackgroundLater)
        if background.keyOpacity != nil { showBackground() }
        refresh()
    }

    private func showBackground() {
        background.show(landscape: isLandscape, availableBytes: NanoEngine.memory.left)
        colorBars()
        if background.isShort { retryBackgroundLater() }
    }

    /// 間隔を倍に延ばしながら試す。出すたびにメモリ不足の知らせが来るときに、点滅させないため。
    private func retryBackgroundLater() {
        backgroundRetry?.invalidate()
        let timer = Timer(timeInterval: backgroundRetryDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.backgroundRetry = nil
                // モデルを読んでいる間は、読み終えたときに出す
                guard self.watch != nil, self.engineState != Self.preparing else { return }
                self.showBackground()
                self.refresh()
            }
        }
        backgroundRetryDelay = min(30, backgroundRetryDelay * 2)
        RunLoop.main.add(timer, forMode: .common)
        backgroundRetry = timer
    }

    private func colorBars() {
        let hasImage = background.keyOpacity != nil
        // 帯の文字が画像に埋もれないように、文字のキーと同じ色を敷く
        let color: UIColor = hasImage ? UIColor {
            UIColor(BoardImageTone.key(.character, dark: $0.userInterfaceStyle == .dark, opacity: BoardImageStyle.defaultOpacity))
        } : .clear
        bar.backgroundColor = color
        bar.tintColor = hasImage ? .label : nil
        adjustBar.backgroundColor = color
        lockBar.backgroundColor = color
        eraseBar.backgroundColor = color
        forgetBar.backgroundColor = color
    }

    /// 中身 (候補の帯と盤面) の高さ。
    private var contentHeight: CGFloat {
        min(view.bounds.height, CGFloat(KeyboardSize.height(landscape: isLandscape, scale: shape.heightScale)))
    }

    /// キーボードの枠の高さを決める。
    ///
    /// 枠の高さを変えると、iOS は指の動きを 0.5 秒ほど止め、座標の基準もずらす。
    /// 調整中は枠を最大にしたままにして、中身の高さだけを変えることで、指に滑らかについてくるようにする。
    private func updateHeight() {
        let scale = adjusting == nil ? shape.heightScale : BoardShape.heightRange.upperBound
        let value = CGFloat(KeyboardSize.height(landscape: isLandscape, scale: scale))
        if let height {
            if height.constant != value { height.constant = value }
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: value)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            height = constraint
        }
    }

    /// アプリの、ユーザー辞書の読みを書く欄 (App/UserDictionaryView.swift)。
    /// 欄の目印をキーボードに渡す方法がないので、ほかではまず使わない設定の組み合わせで見分ける。
    private var isReadingField: Bool {
        textDocumentProxy.keyboardType == .twitter && textDocumentProxy.autocorrectionType == .no && textDocumentProxy.returnKeyType == .done
    }

    private func syncLayoutForSettings() {
        if !settings.qwerty, layout.isQwerty {
            layout = .abc
            qwertyNumberShift = false
        } else if settings.qwerty, layout == .abc {
            layout = .qwerty
            qwertyNumberShift = false
        }
    }

    private func refresh() {
        let erasing = composer.erasure
        composer.convertsKana = !isReadingField
        if layout.isQwerty, adjusting != nil { stopAdjusting() }
        let enter = switch textDocumentProxy.returnKeyType {
        case .go: "開く"
        case .search, .google, .yahoo: "検索"
        case .send: "送信"
        case .done: "完了"
        case .next: "次へ"
        default: "改行"
        }
        board.apply(
            keys: Layouts.keys(layout, needsGlobe: needsInputModeSwitchKey, isComposing: composer.isComposing,
                               enterLabel: enter, qwertyEnabled: settings.qwerty, qwertyNumberShift: qwertyNumberShift),
            shape: layout.isQwerty ? BoardShape() : shape,
            letterCase: layout == .qwertyNumber ? LetterCase() : letterCase,
            editTarget: layout.isQwerty ? nil : adjusting,
            selectedSlot: layout.isQwerty ? nil : selectedSlot,
            imageOpacity: background.keyOpacity,
            isCompact: layout.isQwerty
        )
        // 尋ねている間に候補が変わったら、尋ねるのをやめる
        if let learned = forgetting, adjusting != nil || isShowingLock || erasing != nil || !composer.choices.contains(learned.text) { forgetting = nil }
        bar.isHidden = adjusting != nil || isShowingLock || erasing != nil || forgetting != nil
        forgetBar.isHidden = forgetting == nil
        if let forgetting { forgetBar.show(forgetting.words) }
        eraseBar.isHidden = erasing == nil
        if let erasing { eraseBar.show(erasing.text, count: erasing.count) }
        lockBar.isHidden = !isShowingLock
        lockBar.canReset = shape != BoardShape()
        adjustBar.isHidden = adjusting == nil
        if let adjusting {
            adjustBar.show(target: adjusting, canScale: adjusting == .board || selectedSlot != nil, canUndo: !undoStack.isEmpty,
                           canReset: resetShape() != shape)
        }
        #if STORE
        let status = engineState
        #else
        let memory = NanoEngine.memory
        func mb(_ bytes: Int) -> String { String(format: "%.0f", Double(bytes) / 1_048_576) }
        let status = !engineState.isEmpty ? engineState : !settings.showsStatus ? ""
            : "メモリ \(mb(memory.now))MB（最大 \(mb(memory.peak))、残り \(mb(memory.left))）  変換 \(String(format: "%.0f", Self.engine.milliseconds))ms"
        #endif
        let titles = composer.choices
        // 続きの予測は帯にだけ出す
        if titles.isEmpty || composer.isPredictingNext { isExpanded = false }
        // 選択も候補も同じなら、めくったページのままにする
        let isNew = titles != candidates.titles
        candidates.pages.update(total: titles.count, selected: isNew || composer.chosen != candidates.selected ? composer.chosen : nil,
                                isNew: isNew)
        candidates.titles = titles
        candidates.selected = composer.chosen
        showCandidates(status: status)
    }

    private func showCandidates(status: String = "") {
        bar.show(candidates, reading: composer.readingCaret.map { (String(composer.reading), $0) }, meaning: composer.meaning, status: status, slot: slots.current, canDismiss: !composer.isComposing, canAdjust: !composer.isComposing && !layout.isQwerty, isPredictingNext: composer.isPredictingNext, isExpanded: isExpanded)
        panel.isHidden = !isExpanded
        let isCovered = isExpanded || symbolKind != nil
        board.isHidden = isCovered
        if isCovered { flickGuide.hide() }
        // 一覧の文字が画像に埋もれないようにする
        background.isHidden = isCovered || background.keyOpacity == nil
        if isExpanded { panel.show(candidates, meaning: composer.meaning) }
    }

    // MARK: - 入力

    private func perform(_ action: KeyAction, near: NearKana? = nil) {
        composer.whenQuiet { [weak self] in self?.performNow(action, near: near) }
    }

    private func performNow(_ action: KeyAction, near: NearKana?) {
        composer.convertsKana = !isReadingField
        isShowingLock = false // 打ち始めたら、候補の帯に戻す
        switch action {
        case .kana(let c): composer.type(c, near: near)
        case .text(let text): composer.typeText(layout == .qwertyNumber ? text : letterCase.apply(to: text))
        case .modifyKana: composer.modifyLast()
        case .markKana(let mark): composer.modifyLast(mark)
        case .editReading: composer.editReading()
        case .shift:
            if layout == .qwertyNumber {
                qwertyNumberShift.toggle()
            } else {
                letterCase.press(at: ProcessInfo.processInfo.systemUptime)
            }
        case .moveCursor(let step): composer.moveCursor(by: step)
        case .delete: composer.delete()
        case .space: composer.space()
        case .enter: composer.enter()
        case .switchLayout(let next):
            layout = next == .abc && settings.qwerty ? .qwerty : next
            letterCase = LetterCase()
            qwertyNumberShift = false
            if layout.isQwerty { stopAdjusting() }
        case .symbols(let kind):
            composer.commit()
            openSymbols(kind)
        case .nextKeyboard:
            composer.commit()
            advanceToNextInputMode()
        case .dismiss:
            composer.commit()
            dismissKeyboard()
        }
        refresh()
    }

    private func updateFlickGuide(_ state: FlickGuideState?) {
        guard let state, adjusting == nil, !isExpanded, symbolKind == nil else {
            flickGuide.hide()
            return
        }
        let labels = FlickGuide.labels(for: state.key, letterCase: state.letterCase)
        guard !labels.isEmpty else {
            flickGuide.hide()
            return
        }
        let rect = board.convert(state.keyRect, to: flickGuide)
        flickGuide.show(labels: labels, direction: state.direction,
                        anchor: CGPoint(x: rect.midX, y: rect.midY), keySize: rect.size, imageOpacity: background.keyOpacity)
    }

    // MARK: - 絵文字と顔文字

    private func recentSymbols(_ kind: SymbolKind) -> RecentSymbols {
        RecentSymbols(UserDefaults.standard.stringArray(forKey: "recent.\(kind.rawValue)") ?? [])
    }

    /// iOS 26 で出せる絵文字の版。
    private static let emojiVersion = 16.0

    private func openSymbols(_ kind: SymbolKind) {
        symbolKind = kind
        Self.engine.releaseCaches()
        symbols.show(kind, groups: Self.lookup.symbolGroups(kind, recent: recentSymbols(kind), maxEmojiVersion: Self.emojiVersion))
    }

    private func closeSymbols() {
        symbolKind = nil
        symbols.hide()
    }

    private func enterSymbol(_ text: String) {
        guard let symbolKind else { return }
        giveFeedback()
        // 「最近」の並びは、次に開いたときに変える。続けて押すときに動かないようにするため
        var recent = recentSymbols(symbolKind)
        recent.use(text)
        UserDefaults.standard.set(recent.items, forKey: "recent.\(symbolKind.rawValue)")
        composer.insertDirectly(text)
        refresh()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        composer.dropIfLost(isNotified: true)
        refresh()
    }

    // MARK: - 盤面の調整

    private func loadShape() -> BoardShape { slots.shape(landscape: isLandscape) }

    private func saveShape() { slots.save(shape, landscape: isLandscape) }

    /// 盤面の調整を使えるか。期限はここで判定するので、アプリを開かなくても切り替わる。
    private var canAdjust: Bool {
        #if STORE
        let key = "entitlement.lastSeen"
        let now = Entitlement.latest(Date(), UserDefaults.standard.object(forKey: key) as? Date)
        UserDefaults.standard.set(now, forKey: key)
        return (SharedFolder.group?.entitlement ?? Entitlement()).state(now: now).canAdjust
        #else
        return true
        #endif
    }

    private func connectAdjusting() {
        bar.onAdjust = { [weak self] in
            guard let self else { return }
            self.composer.commit()
            self.closeSymbols()
            // 止めるのは入口だけ。調整の途中で期限が来ても、最後まで続けられる
            if self.canAdjust { self.adjusting = .board } else { self.isShowingLock = true }
            self.refresh()
        }
        lockBar.onReset = { [weak self] in
            self?.isShowingLock = false
            self?.apply(BoardShape())
            self?.updateHeight()
        }
        lockBar.onClose = { [weak self] in
            self?.isShowingLock = false
            self?.refresh()
        }
        board.onSelect = { [weak self] slot in
            self?.selectedSlot = slot
            self?.refresh()
        }
        board.onEditBegan = { [weak self] in self?.remember() }
        board.onEditChanged = { [weak self] next in
            self?.shape = next
            self?.refresh()
        }
        board.onEditEnded = { [weak self] in self?.saveShape() }
        adjustBar.onTarget = { [weak self] target in
            self?.adjusting = target
            self?.selectedSlot = nil
            self?.refresh()
        }
        adjustBar.onScale = { [weak self] step in
            guard let self else { return }
            var next = self.shape
            if self.adjusting == .board {
                next.setHeightScale(next.heightScale + step * 0.05)
            } else if let slot = self.selectedSlot {
                var key = next.adjustment(for: slot)
                key.scale += step * 0.05
                next.setAdjustment(key, for: slot)
            }
            self.change(to: next)
        }
        adjustBar.onHeightDrag = { [weak self] in self?.dragHeight($0) }
        adjustBar.onReset = { [weak self] in
            guard let self else { return }
            self.change(to: self.resetShape())
        }
        adjustBar.onUndo = { [weak self] in
            guard let self, let last = self.undoStack.popLast() else { return }
            self.apply(last)
        }
        adjustBar.onMoveDrag = { [weak self] in self?.dragBoard($0) }
        adjustBar.onDone = { [weak self] in
            self?.stopAdjusting()
            self?.refresh()
        }
    }

    private func dragHeight(_ gesture: UIPanGestureRecognizer) {
        let distance = view.bounds.height - gesture.location(in: view).y
        switch gesture.state {
        case .began:
            remember()
            heightDrag = (distance, shape.heightScale)
        case .changed:
            guard let heightDrag else { return }
            shape.setHeightScale(heightDrag.scale + Double(distance - heightDrag.distance) / KeyboardSize.board(landscape: isLandscape))
            view.setNeedsLayout()
            refresh()
        default:
            heightDrag = nil
            saveShape()
        }
    }

    private func dragBoard(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: view)
        switch gesture.state {
        case .began:
            remember()
            moveDrag = (point, shape)
        case .changed:
            guard let moveDrag, board.bounds.width > 0, board.bounds.height > 0 else { return }
            shape = moveDrag.shape.shifted(by: BoardPoint(Double((point.x - moveDrag.start.x) / board.bounds.width),
                                                          Double((point.y - moveDrag.start.y) / board.bounds.height)))
            refresh()
        default:
            moveDrag = nil
            saveShape()
        }
    }

    /// 「初期化」のあとの形。全体なら変形と高さ、ボタンなら選んだもの (なければすべて) を元に戻す。
    private func resetShape() -> BoardShape {
        var next = shape
        if adjusting == .board { next.resetBoard() } else if let selectedSlot { next.resetKey(selectedSlot) } else { next.resetAllKeys() }
        return next
    }

    private func change(to next: BoardShape) {
        guard next != shape else { return }
        remember()
        apply(next)
    }

    private func apply(_ next: BoardShape) {
        shape = next
        saveShape()
        view.setNeedsLayout()
        refresh()
    }

    private func remember() {
        undoStack.append(shape)
        if undoStack.count > 30 { undoStack.removeFirst() }
    }

    private func stopAdjusting() {
        isShowingLock = false
        adjusting = nil
        selectedSlot = nil
        undoStack = []
    }

    // MARK: - TextTarget

    var textBefore: String { textDocumentProxy.documentContextBeforeInput ?? "" }
    var textAfter: String { textDocumentProxy.documentContextAfterInput ?? "" }
    var hasText: Bool { textDocumentProxy.hasText }

    func setMarked(_ text: String, caret: Int) {
        textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: caret, length: 0))
    }

    func moveCaret(by offset: Int) {
        // 絵文字の途中で止まらないように、見えている文字を UTF-16 の長さに直す
        let count = offset < 0
            ? (textDocumentProxy.documentContextBeforeInput ?? "").suffix(-offset).utf16.count
            : (textDocumentProxy.documentContextAfterInput ?? "").prefix(offset).utf16.count
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset < 0 ? -max(1, count) : max(1, count))
    }

    func insert(_ text: String) { textDocumentProxy.insertText(text) }

    var hasSelection: Bool { textDocumentProxy.selectedText?.isEmpty == false }

    var isPrivateField: Bool {
        if textDocumentProxy.isSecureTextEntry == true { return true }
        if let type = textDocumentProxy.textContentType {
            switch type {
            case .password, .newPassword, .oneTimeCode, .creditCardNumber:
                return true
            default:
                break
            }
        }
        return false
    }

    func deleteBackward() { textDocumentProxy.deleteBackward() }

    func unmark() { textDocumentProxy.unmarkText() }
}
