// SPDX-License-Identifier: MIT

import NanoFlickCore
import UIKit
import WebKit

/// 絵文字の一覧。種類ごとに縦に並べる。
///
/// UILabel などで描くと、iOS が 1 個あたり 50KB ほどの絵をこのプロセスに溜め続け、キーボードのメモリの上限を超える。
/// WKWebView は別のプロセスで描くので、増える量は画面数枚分で止まる。
final class EmojiView: UIView, WKScriptMessageHandler, WKNavigationDelegate {
    var onChoose: ((String) -> Void)?
    /// 指で動かして、見えている種類が変わった。
    var onGroup: ((Int) -> Void)?
    private var web: WKWebView?
    private var groups: [SymbolGroup] = []

    func show(_ groups: [SymbolGroup]) {
        self.groups = groups
        let web = web ?? makeWeb()
        web.loadHTMLString(Self.page(groups), baseURL: nil)
    }

    /// 描いているプロセスごと手放す。
    func release() {
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web?.removeFromSuperview()
        web = nil
        groups = []
    }

    func open(_ group: Int) { web?.evaluateJavaScript("open_(\(group))") }

    private func makeWeb() -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.userContentController.add(Weak(self), name: "keys")
        let web = WKWebView(frame: bounds, configuration: settings)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.showsHorizontalScrollIndicator = false
        web.scrollView.hideEdgeEffects()
        web.navigationDelegate = self
        addSubview(web)
        self.web = web
        return web
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        web?.frame = bounds
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let emoji = message.body as? String { onChoose?(emoji) } else if let group = message.body as? Int { onGroup?(group) }
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
        if !groups.isEmpty { web.loadHTMLString(Self.page(groups), baseURL: nil) }
    }

    /// 通信はせず、この文字列だけを表示する。
    private static func page(_ groups: [SymbolGroup]) -> String {
        """
        <!DOCTYPE html><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no">
        <style>
        * { -webkit-user-select: none; -webkit-touch-callout: none; -webkit-tap-highlight-color: transparent; touch-action: manipulation }
        body { margin: 0; background: transparent; font: 30px/40px -apple-system }
        section { display: grid; grid-template-columns: repeat(auto-fill, minmax(42px, 1fr)); padding: 2px 4px 10px }
        b { font-weight: normal; height: 44px; line-height: 44px; text-align: center; border-radius: 8px; white-space: nowrap }
        b:active { background: rgba(128, 128, 128, .35) }
        </style>
        <body>\(groups.map { "<section>" + $0.items.map { "<b role=button>\($0)</b>" }.joined() + "</section>" }.joined())
        <script>
        const send = x => webkit.messageHandlers.keys.postMessage(x), all = [...document.querySelectorAll("section")]
        let now = 0, hold = 0
        const open_ = i => { now = i; hold = Date.now() + 300; scrollTo(0, all[i].offsetTop) }
        document.body.addEventListener("touchstart", () => {})
        document.body.addEventListener("click", e => { if (e.target.tagName == "B") send(e.target.textContent) })
        addEventListener("scroll", () => {
          if (Date.now() < hold) return
          const i = all.findLastIndex(s => s.offsetTop <= scrollY + 24)
          if (i >= 0 && i != now) send(now = i)
        }, { passive: true })
        </script>
        """
    }

    /// WKUserContentController は渡したものを持ち続けるので、弱い参照を挟む。
    private final class Weak: NSObject, WKScriptMessageHandler {
        weak var target: EmojiView?
        init(_ target: EmojiView) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
