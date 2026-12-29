// SPDX-License-Identifier: MIT

import SwiftUI
import UIKit

/// ためし打ちの欄。SwiftUI の TextField は、キーボードの最初の 1〜2 字を勝手に確定することがあるので使わない。
struct TryField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isTyping: Bool
    static let placeholder = "ここに入力"

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.accessibilityIdentifier = "try"
        view.accessibilityLabel = "ためし打ち"
        // iOS 26 からは、低い欄の中身が端の効果で全体にぼける
        for edge in [view.topEdgeEffect, view.leftEdgeEffect, view.bottomEdgeEffect, view.rightEdgeEffect] { edge.isHidden = true }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text { view.text = text }
        guard isTyping != view.isFirstResponder else { return }
        // 画面を作り直している間に、欄の状態を変えない
        DispatchQueue.main.async {
            guard context.coordinator.parent.isTyping != view.isFirstResponder else { return }
            if context.coordinator.parent.isTyping { view.becomeFirstResponder() } else { view.resignFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TryField

        init(_ parent: TryField) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) { parent.text = view.text }
        func textViewDidBeginEditing(_ view: UITextView) { parent.isTyping = true }
        func textViewDidEndEditing(_ view: UITextView) { parent.isTyping = false }
    }
}
