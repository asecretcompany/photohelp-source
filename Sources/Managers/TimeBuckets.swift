import Foundation

/// Pure utility for time-window candidate-pair selection.
/// Enables O(N) near-duplicate candidate generation (vs. O(N²) brute force).
enum TimeBuckets {
    /// Returns index pairs (i, j) where |dates[i] - dates[j]| <= windowSeconds.
    /// Input must be sorted ascending by date. O(N) sliding-window algorithm.
    static func candidatePairs(dates: [Date], windowSeconds: Double = 60) -> [(Int, Int)] {
        var pairs: [(Int, Int)] = []
        var left = 0

        for right in 0..<dates.count {
            // Advance left until window condition holds
            while left < right && dates[right].timeIntervalSince(dates[left]) > windowSeconds {
                left += 1
            }
            // All indices in [left, right) are within window of right
            for i in left..<right {
                pairs.append((i, right))
            }
        }
        return pairs
    }
}
