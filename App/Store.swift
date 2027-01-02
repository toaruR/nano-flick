// SPDX-License-Identifier: MIT

import NanoFlickCore
import StoreKit
import SwiftUI

/// 盤面の調整の体験と買い切り。結果を共有の場所に書き、キーボードはそれを読むだけ。
@MainActor
final class Store: ObservableObject {
    /// ストア用のビルドでだけ売る。自分でビルドした版では、すべて使える。
    static let isSelling: Bool = {
        #if STORE
        return true
        #else
        return false
        #endif
    }()

    @Published private(set) var state = Entitlement.State.notStarted
    @Published private(set) var daysLeft: Int?
    @Published private(set) var trial: Product?
    @Published private(set) var full: Product?
    @Published private(set) var isBusy = false
    @Published private(set) var message: String?

    private var entitlement = SharedFolder.group?.entitlement ?? Entitlement()
    private var updates: Task<Void, Never>?

    /// 盤面の変形と、画像の変更ができる。
    var canAdjust: Bool { !Self.isSelling || state.canAdjust }

    init() {
        guard Self.isSelling else { return }
        show()
        // 承認待ちの購入や返金は、アプリを開いている間にも届く
        updates = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self else { return }
                let isSaved = await self.refresh()
                if isSaved, case .verified(let transaction) = update { await transaction.finish() }
            }
        }
    }

    deinit { updates?.cancel() }

    /// 起動したときと、アプリに戻ったとき。
    func reload() async {
        guard Self.isSelling else { return }
        await refresh()
        guard trial == nil || full == nil else { return }
        do {
            let products = try await Product.products(for: [Entitlement.trialProduct, Entitlement.fullProduct])
            trial = products.first { $0.id == Entitlement.trialProduct }
            full = products.first { $0.id == Entitlement.fullProduct }
        } catch { /* 画面に「読み込み直す」を出す */ }
    }

    func buy(_ product: Product, with purchase: PurchaseAction) async {
        await run("購入できませんでした。時間をおいて、もう一度試してください。") {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                // 書けなかったら終わらせない。次に開いたときに、もう一度届く
                if await self.refresh() { await transaction.finish() }
            case .success(.unverified):
                self.message = "購入を確かめられませんでした。「購入を復元」を試してください。"
            case .pending:
                self.message = "承認を待っています。承認されると使えるようになります。"
            case .userCancelled: break
            @unknown default: break
            }
        }
    }

    func restore() async {
        await run("復元できませんでした。通信を確かめて、もう一度試してください。") {
            try await AppStore.sync()
            guard await self.refresh() else { return }
            self.message = self.state == .notStarted ? "購入の記録はありませんでした。" : "購入の記録を確かめました。"
        }
    }

    private func run(_ failure: String, _ action: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        do { try await action() } catch StoreKitError.userCancelled {} catch { message = failure }
    }

    /// 購入の記録を読んで、キーボードに伝える。伝えられたら true。
    @discardableResult
    private func refresh() async -> Bool {
        let trial = await Self.record(Entitlement.trialProduct), full = await Self.record(Entitlement.fullProduct)
        entitlement.apply(trial: trial, full: full)
        show()
        do {
            guard let group = SharedFolder.group else { throw CocoaError(.fileNoSuchFile) }
            try group.save(entitlement)
            return true
        } catch {
            message = "キーボードに伝えられませんでした。アプリを開き直してください。"
            return false
        }
    }

    /// Transaction は SwiftUI にもあるので、StoreKit を付けて区別する。
    /// currentEntitlements は、返金と「まだ確かめられない」を区別できないので、最後の記録を見る。
    private static func record(_ id: String) async -> Entitlement.Record {
        guard case .verified(let transaction)? = await StoreKit.Transaction.latest(for: id) else { return .unknown }
        // 復元しても体験が延びないように、最初に買った日時を使う
        return transaction.revocationDate == nil ? .owned(since: transaction.originalPurchaseDate) : .revoked
    }

    private func show() {
        let key = "entitlement.lastSeen"
        let now = Entitlement.latest(Date(), UserDefaults.standard.object(forKey: key) as? Date)
        UserDefaults.standard.set(now, forKey: key)
        state = entitlement.state(now: now)
        daysLeft = entitlement.daysLeft(now: now)
    }
}

struct StoreSection: View {
    @ObservedObject var store: Store
    @Environment(\.purchase) private var purchase
    /// 画面は日本語だけなので、端末の言語に合わせない。
    private static let dateStyle = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "ja_JP"))

    var body: some View {
        Section {
            if store.state == .notStarted || store.state == .expired {
                BoardDemo().listRowInsets(EdgeInsets())
            }
            switch store.state {
            case .notStarted:
                Text("盤面の形、キーの位置と大きさ、背景画像を、手に合わせて変えられます。まず \(Entitlement.trialDays) 日間、無料で試せます。")
                if let trial = store.trial {
                    Button("\(Entitlement.trialDays) 日間無料で試す") { buy(trial) }
                }
            case .trial(let end):
                LabeledContent("無料体験", value: "あと \(store.daysLeft ?? 0) 日")
                LabeledContent("期限", value: end.formatted(Self.dateStyle))
            case .expired:
                Text("無料体験は終わりました。作った盤面と画像は、そのまま使えます。新しく変えるには、買い切りの購入が必要です。")
            case .purchased:
                Label("購入済み", systemImage: "checkmark.circle")
            }
            if store.state != .purchased {
                if let full = store.full {
                    Button("買い切りで購入（\(full.displayPrice)）") { buy(full) }
                } else {
                    Button("価格を読み込み直す") { Task { await store.reload() } }
                }
                Button("購入を復元") { Task { await store.restore() } }
            }
            if store.isBusy { ProgressView() }
            if let message = store.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("盤面の調整")
        } footer: {
            if store.state != .purchased { Text(terms) }
        }
        .disabled(store.isBusy)
    }

    private var terms: String {
        let price = store.full.map { "\($0.displayPrice) の買い切り" } ?? "買い切り"
        return "無料体験は \(Entitlement.trialDays) 日間です。終わると、盤面の変形、背景画像の追加・変更、キーの濃さの変更ができなくなります。続けて使うには\(price)を購入します。自動で課金されることはありません。入力、変換、学習、作った盤面と画像の表示は、購入しなくても使えます。"
    }

    private func buy(_ product: Product) { Task { await store.buy(product, with: purchase) } }
}
