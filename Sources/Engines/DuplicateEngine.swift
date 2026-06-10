import Foundation
import Photos
import UIKit

@MainActor
class DuplicateEngine: ObservableObject {
    @Published var isScanning = false
    @Published var exactDuplicates: [[PHAsset]] = []
    @Published var nearMatches: [[PHAsset]] = []
    @Published var scanProgress: Double = 0  // 0.0–1.0 for progress bar

    private let scanner = DuplicateScanner()
    private let ignoredStore = IgnoredAssetsStore.shared

    // MARK: - Exact Matches

    func scanForExactDuplicates() async {
        isScanning = true
        scanProgress = 0
        exactDuplicates.removeAll()

        let groups = await scanner.findExactDuplicates { [weak self] scanned, total in
            Task { @MainActor [weak self] in
                self?.scanProgress = total > 0 ? Double(scanned) / Double(total) : 0
            }
        }

        exactDuplicates = groups.filter { group in
            !ignoredStore.isGroupIgnored(group.map { $0.localIdentifier }, context: .exactDuplicates)
        }
        isScanning = false
        scanProgress = 1.0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    // MARK: - Near Matches

    func scanForNearMatches() async {
        isScanning = true
        scanProgress = 0
        nearMatches.removeAll()

        let groups = await scanner.findNearDuplicates { [weak self] scanned, total in
            Task { @MainActor [weak self] in
                self?.scanProgress = total > 0 ? Double(scanned) / Double(total) : 0
            }
        }

        nearMatches = groups.filter { group in
            !ignoredStore.isGroupIgnored(group.map { $0.localIdentifier }, context: .nearMatches)
        }
        isScanning = false
        scanProgress = 1.0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    // MARK: - Mutations

    /// Removes a deleted asset from both duplicate lists immediately (no rescan needed).
    func removeDeletedAsset(_ asset: PHAsset) {
        let id = asset.localIdentifier

        exactDuplicates = exactDuplicates.compactMap { group in
            let filtered = group.filter { $0.localIdentifier != id }
            return filtered.count > 1 ? filtered : nil
        }

        nearMatches = nearMatches.compactMap { group in
            let filtered = group.filter { $0.localIdentifier != id }
            return filtered.count > 1 ? filtered : nil
        }
    }

    /// Ignores a group so it won't appear in future scans,
    /// and immediately removes it from the current results.
    func ignoreExactDuplicateGroup(at index: Int) {
        guard index < exactDuplicates.count else { return }
        let group = exactDuplicates[index]
        let ids = group.map { $0.localIdentifier }
        ignoredStore.ignoreGroup(ids, context: .exactDuplicates)
        exactDuplicates.remove(at: index)
    }

    func ignoreNearMatchGroup(at index: Int) {
        guard index < nearMatches.count else { return }
        let group = nearMatches[index]
        let ids = group.map { $0.localIdentifier }
        ignoredStore.ignoreGroup(ids, context: .nearMatches)
        nearMatches.remove(at: index)
    }

    /// Number of currently ignored groups per context.
    var ignoredExactCount: Int { ignoredStore.ignoredCount(for: .exactDuplicates) }
    var ignoredNearCount: Int { ignoredStore.ignoredCount(for: .nearMatches) }

    func clearIgnored(for context: IgnoredAssetsStore.Context) {
        ignoredStore.clearAll(for: context)
    }
}
