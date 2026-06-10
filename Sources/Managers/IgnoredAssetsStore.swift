import Foundation

/// Lightweight UserDefaults-backed store for "ignored" asset groups.
/// Each context (exactDuplicates, nearMatches, spaceHogs) has its own independent set.
///
/// Groups are keyed by a **canonical ID**: the sorted, joined `localIdentifier`s of
/// all assets in the group. This is stable across rescans because Photos framework
/// always returns the same identifiers for the same library items.
///
/// `@unchecked Sendable`: the class holds no mutable stored state of its own —
/// all state lives in `UserDefaults` (which is thread-safe), so the shared
/// singleton is safe to use from any actor/concurrency domain.
final class IgnoredAssetsStore: @unchecked Sendable {
    
    enum Context: String, CaseIterable {
        case exactDuplicates = "ignored_exact_duplicates"
        case nearMatches     = "ignored_near_matches"
        case spaceHogs       = "ignored_space_hogs"
        case screenshots     = "ignored_screenshots"
        case blurryPhotos    = "ignored_blurry"
        case eyesClosed      = "ignored_eyes_closed"
        case messagingJunk   = "ignored_messaging_junk"
        case photoRaw        = "ignored_photo_raw"
        case photoLive       = "ignored_photo_live"
        case photoBurst      = "ignored_photo_burst"
        case photoJPEG       = "ignored_photo_jpeg"
        case accidentalPhotos  = "ignored_accidental"
        case smudgedPhotos     = "ignored_smudged"
    }
    
    static let shared = IgnoredAssetsStore()
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }
    
    // MARK: - Public API
    
    /// Ignore a group of asset IDs. The canonical key is the sorted+joined identifiers.
    func ignoreGroup(_ assetIDs: [String], context: Context) {
        var set = ignoredSet(for: context)
        let key = canonicalKey(for: assetIDs)
        set.insert(key)
        save(set, for: context)
    }
    
    /// Un-ignore a previously ignored group.
    func unignoreGroup(_ assetIDs: [String], context: Context) {
        var set = ignoredSet(for: context)
        let key = canonicalKey(for: assetIDs)
        set.remove(key)
        save(set, for: context)
    }
    
    /// Check if a group is currently ignored.
    func isGroupIgnored(_ assetIDs: [String], context: Context) -> Bool {
        let key = canonicalKey(for: assetIDs)
        return ignoredSet(for: context).contains(key)
    }
    
    /// Returns all ignored canonical keys for a context.
    func allIgnoredKeys(for context: Context) -> Set<String> {
        return ignoredSet(for: context)
    }
    
    /// Returns the count of ignored groups for a context.
    func ignoredCount(for context: Context) -> Int {
        return ignoredSet(for: context).count
    }
    
    /// Clears all ignored groups for a context.
    func clearAll(for context: Context) {
        save([], for: context)
    }
    
    // MARK: - Private Helpers
    
    /// Canonical key: sort identifiers so group order doesn't matter, then join.
    private func canonicalKey(for assetIDs: [String]) -> String {
        return assetIDs.sorted().joined(separator: "|")
    }
    
    private func ignoredSet(for context: Context) -> Set<String> {
        let array = defaults.stringArray(forKey: context.rawValue) ?? []
        return Set(array)
    }
    
    private func save(_ set: Set<String>, for context: Context) {
        defaults.set(Array(set), forKey: context.rawValue)
    }
}
