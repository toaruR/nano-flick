// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@Suite("盤面の調整の体験と購入")
struct EntitlementTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var end: Date { after(days: 7) }

    private func after(days: Double, seconds: Double = 0) -> Date { start.addingTimeInterval(days * 86400 + seconds) }

    @Test("体験を始めるまでは調整できない")
    func notStarted() {
        let state = Entitlement().state(now: start)
        #expect(state == .notStarted)
        #expect(!state.canAdjust)
        #expect(Entitlement().daysLeft(now: start) == nil)
    }

    @Test("体験は 7 日ちょうどで終わる")
    func trialEndsAfterSevenDays() {
        let trial = Entitlement(trialStart: start)
        #expect(trial.state(now: start) == .trial(until: end))
        #expect(trial.state(now: after(days: 7, seconds: -1)).canAdjust)
        #expect(trial.state(now: end) == .expired)
        #expect(!trial.state(now: end).canAdjust)
    }

    @Test("残り日数は切り上げる")
    func daysLeftRoundsUp() {
        let trial = Entitlement(trialStart: start)
        #expect(trial.daysLeft(now: start) == 7)
        #expect(trial.daysLeft(now: after(days: 1)) == 6)
        #expect(trial.daysLeft(now: after(days: 7, seconds: -1)) == 1)
        #expect(trial.daysLeft(now: end) == nil)
        // 端末の時計が、Apple の購入日時より遅れている
        #expect(trial.daysLeft(now: after(days: -1)) == 7)
    }

    @Test("時計を戻しても体験は延びない")
    func clockRollback() {
        let trial = Entitlement(trialStart: start)
        #expect(trial.state(now: after(days: 1), lastSeen: after(days: 8)) == .expired)
        #expect(trial.daysLeft(now: after(days: 1), lastSeen: after(days: 5)) == 2)
        #expect(Entitlement.latest(after(days: 1), after(days: 5)) == after(days: 5))
        #expect(Entitlement.latest(after(days: 6), after(days: 5)) == after(days: 6))
    }

    @Test("買えば期限も時計も関係ない。返金されたら体験の期限で決まる")
    func purchase() {
        var item = Entitlement(isPurchased: true)
        #expect(item.state(now: start) == .purchased)
        item.trialStart = start
        #expect(item.state(now: after(days: 100), lastSeen: after(days: 200)) == .purchased)
        #expect(item.state(now: start).canAdjust)
        item.isPurchased = false
        #expect(item.state(now: after(days: 100)) == .expired)
    }

    @Test("購入の記録を反映する。確かめられなければ前のまま")
    func records() {
        var item = Entitlement()
        item.apply(trial: .unknown, full: .unknown)
        #expect(item == Entitlement())
        item.apply(trial: .owned(since: start), full: .unknown)
        #expect(item == Entitlement(trialStart: start))
        item.apply(trial: .unknown, full: .owned(since: start))
        #expect(item == Entitlement(trialStart: start, isPurchased: true))
        item.apply(trial: .unknown, full: .unknown)
        #expect(item.isPurchased)
        item.apply(trial: .revoked, full: .revoked)
        #expect(item == Entitlement(trialStart: start))
    }
}
