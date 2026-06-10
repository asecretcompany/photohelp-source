import Testing
import Foundation
@testable import PhotoHelp

struct TimeBucketsTests {
    @Test func emptyInputReturnsNoPairs() {
        #expect(TimeBuckets.candidatePairs(dates: [], windowSeconds: 60).isEmpty)
    }

    @Test func singleElementReturnsNoPairs() {
        let dates = [Date()]
        #expect(TimeBuckets.candidatePairs(dates: dates, windowSeconds: 60).isEmpty)
    }

    @Test func allSameSecondAllPairWithEachOther() {
        let d = Date()
        let dates = [d, d, d, d]
        let pairs = TimeBuckets.candidatePairs(dates: dates, windowSeconds: 60)
        // 4 items, all within window → C(4,2) = 6 pairs
        #expect(pairs.count == 6)
    }

    @Test func outsideWindowNotPaired() {
        let base = Date(timeIntervalSince1970: 1_000_000)
        let dates = [base, base.addingTimeInterval(30), base.addingTimeInterval(90)]
        // 0↔1: 30s (in window), 0↔2: 90s (out), 1↔2: 60s (boundary — equal is in)
        let pairs = TimeBuckets.candidatePairs(dates: dates, windowSeconds: 60)
        #expect(pairs.count == 2)  // (0,1) and (1,2)
    }

    @Test func pairsAreOrderedLeftLessThanRight() {
        let base = Date(timeIntervalSince1970: 1_000_000)
        let dates = [base, base.addingTimeInterval(10), base.addingTimeInterval(20)]
        let pairs = TimeBuckets.candidatePairs(dates: dates, windowSeconds: 60)
        for (i, j) in pairs {
            #expect(i < j)
        }
    }
}
