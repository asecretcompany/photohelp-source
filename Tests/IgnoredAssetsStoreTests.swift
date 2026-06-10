import Testing
import Foundation
@testable import PhotoHelp

struct IgnoredAssetsStoreTests {
    private func makeStore() -> IgnoredAssetsStore {
        // Use a suiteName that's unique to avoid polluting UserDefaults.standard
        let suiteName = "test_ignored_\(UUID().uuidString)"
        return IgnoredAssetsStore(UserDefaults(suiteName: suiteName)!)
    }

    @Test func freshStoreIsEmpty() {
        let store = makeStore()
        #expect(store.ignoredCount(for: .exactDuplicates) == 0)
    }

    @Test func canonicalKeyIsSortedAndJoined() {
        let store = makeStore()
        // Ignoring ["b", "a"] should be treated the same as ["a", "b"]
        store.ignoreGroup(["b", "a"], context: .exactDuplicates)
        #expect(store.isGroupIgnored(["a", "b"], context: .exactDuplicates))
        #expect(store.isGroupIgnored(["b", "a"], context: .exactDuplicates))
    }

    @Test func perContextIsolation() {
        let store = makeStore()
        store.ignoreGroup(["x"], context: .exactDuplicates)
        #expect(store.isGroupIgnored(["x"], context: .exactDuplicates))
        #expect(!store.isGroupIgnored(["x"], context: .nearMatches))
    }

    @Test func countIncreasesOnIgnore() {
        let store = makeStore()
        store.ignoreGroup(["a"], context: .blurryPhotos)
        store.ignoreGroup(["b"], context: .blurryPhotos)
        #expect(store.ignoredCount(for: .blurryPhotos) == 2)
    }

    @Test func clearAllResetsCount() {
        let store = makeStore()
        store.ignoreGroup(["a"], context: .screenshots)
        store.clearAll(for: .screenshots)
        #expect(store.ignoredCount(for: .screenshots) == 0)
    }
}
