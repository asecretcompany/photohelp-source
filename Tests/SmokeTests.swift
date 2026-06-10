import Testing
@testable import PhotoHelp

struct SmokeTests {

    @Test func ignoredAssetsStoreContextsExist() {
        #expect(!IgnoredAssetsStore.Context.allCases.isEmpty)
    }

    @Test func ignoredAssetsStoreContextKeysAreUnique() {
        let rawValues = IgnoredAssetsStore.Context.allCases.map(\.rawValue)
        #expect(Set(rawValues).count == rawValues.count)
    }
}
