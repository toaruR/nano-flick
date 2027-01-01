// SPDX-License-Identifier: MIT

import Accessibility
import AVFoundation
import SwiftUI

/// 盤面を変形する様子を、音なしで繰り返す。体験を始める前に、何を試せるのかを見せる。
struct BoardDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var allowsAnimatedImages = AccessibilitySettings.animatedImagesEnabled
    @State private var isOnScreen = false
    /// 一度も動かしていない間は、完成した盤面の静止画を出す。
    @State private var hasPlayed = false
    /// たたいて選んだ再生か停止。選ぶまでは、端末の動きの設定に合わせる。
    @State private var choice: Bool?

    private var wantsPlay: Bool { choice ?? (!reduceMotion && allowsAnimatedImages) }
    private var isPlaying: Bool { wantsPlay && isOnScreen && phase == .active }

    var body: some View {
        ZStack {
            if let url = Bundle.main.url(forResource: "board-demo", withExtension: "mp4") {
                LoopingVideo(url: url, isPlaying: isPlaying)
            }
            if !hasPlayed, let still = UIImage(named: "board-demo.jpg") {
                Image(uiImage: still).resizable()
            }
            if !wantsPlay {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 52))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.55))
            }
        }
        .aspectRatio(1080 / 628, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { choice = !wantsPlay }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onChange(of: isPlaying, initial: true) { if isPlaying { hasPlayed = true } }
        .onReceive(NotificationCenter.default.publisher(for: AccessibilitySettings.animatedImagesEnabledDidChangeNotification)) { _ in
            allowsAnimatedImages = AccessibilitySettings.animatedImagesEnabled
        }
        .accessibilityElement()
        .accessibilityLabel("盤面の四隅と辺を引いて形を変え、キーを動かす様子")
        .accessibilityValue(wantsPlay ? "再生中" : "停止中")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { choice = !wantsPlay }
    }
}

private struct LoopingVideo: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool

    func makeUIView(context: Context) -> LoopingVideoView { LoopingVideoView(url: url) }

    func updateUIView(_ view: LoopingVideoView, context: Context) { view.isPlaying = isPlaying }
}

private final class LoopingVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            if isPlaying { player.play() } else { player.pause() }
        }
    }

    init(url: URL) {
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        super.init(frame: .zero)
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false // 見ている間も、自動ロックを止めない
        (layer as? AVPlayerLayer)?.player = player
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
