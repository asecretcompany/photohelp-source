import Foundation
import Photos
import CryptoKit
import Vision

actor DuplicateScanner {

    private let cache = AnalysisCacheStore.shared

    // Sendable snapshot of feature print data that can cross actor boundaries.
    private struct PrintEntry: Sendable {
        let asset: PHAsset
        let data: Data
        let count: Int
    }

    // MARK: - Exact Duplicates

    /// Returns confirmed exact-duplicate groups.
    /// Progress: (scanned, total) hashing phase only.
    func findExactDuplicates(
        progressHandler: @escaping @Sendable (Int, Int) -> Void
    ) async -> [DuplicateGroup] {
        // Fetch all images sorted by creation date
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: fetchOptions)

        var allAssets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in allAssets.append(asset) }

        guard !allAssets.isEmpty else { return [] }

        // Metadata fast-pass: bucket by (roundedDate, width, height)
        var metaBuckets: [String: [PHAsset]] = [:]
        for asset in allAssets {
            guard let ts = asset.creationDate?.timeIntervalSince1970 else { continue }
            let key = "\(Int(ts))_\(asset.pixelWidth)x\(asset.pixelHeight)"
            metaBuckets[key, default: []].append(asset)
        }
        let candidates = metaBuckets.values.filter { $0.count > 1 }.flatMap { $0 }

        // Hash confirmation: bounded TaskGroup (concurrency 4)
        let total = candidates.count
        var hashGroups: [String: [PHAsset]] = [:]
        var scanned = 0

        await withTaskGroup(of: (String, PHAsset)?.self) { group in
            var index = 0
            // Seed initial slots
            for asset in candidates.prefix(4) {
                let a = asset
                group.addTask { await Self.sha256(for: a).map { ($0, a) } }
                index += 1
            }
            for await taskResult in group {
                if let (hash, asset) = taskResult {
                    hashGroups[hash, default: []].append(asset)
                }
                scanned += 1
                progressHandler(scanned, total)
                if index < candidates.count {
                    let next = candidates[index]
                    group.addTask { await Self.sha256(for: next).map { ($0, next) } }
                    index += 1
                }
            }
        }

        let rawGroups = hashGroups.values.filter { $0.count > 1 }.map { Array($0) }
        var duplicateGroups: [DuplicateGroup] = []
        for group in rawGroups {
            let scored = await BestShotScorer.scoredAssets(group)
            let bestID = scored.first?.asset.localIdentifier
            duplicateGroups.append(DuplicateGroup(assets: group, recommendedKeepID: bestID))
        }
        return duplicateGroups
    }

    // MARK: - Near Duplicates

    /// Returns near-duplicate groups using time-bucketed feature print comparison.
    /// Progress: (computed, total) feature print generation phase.
    func findNearDuplicates(
        progressHandler: @escaping @Sendable (Int, Int) -> Void
    ) async -> [DuplicateGroup] {
        // Fetch assets sorted by creation date (required for time-bucketing)
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let fetchResult = PHAsset.fetchAssets(with: fetchOptions)

        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in assets.append(asset) }

        guard !assets.isEmpty else { return [] }

        var prints: [PrintEntry] = []
        let total = assets.count
        var processed = 0

        // Bounded TaskGroup (concurrency 4) — same pattern as QualityEngine
        await withTaskGroup(of: PrintEntry?.self) { group in
            var index = 0
            for asset in assets.prefix(4) {
                let a = asset
                group.addTask { await self.featurePrintEntry(for: a) }
                index += 1
            }
            for await taskResult in group {
                if let entry = taskResult { prints.append(entry) }
                processed += 1
                progressHandler(processed, total)
                if index < assets.count {
                    let next = assets[index]
                    group.addTask { await self.featurePrintEntry(for: next) }
                    index += 1
                }
            }
        }

        // TaskGroup delivers results in completion order, not fetch order.
        // TimeBuckets requires sorted-by-date input, so re-sort here.
        prints.sort { ($0.asset.creationDate ?? .distantPast) < ($1.asset.creationDate ?? .distantPast) }

        // Time-bucketed candidate pairs (O(N) sliding window)
        let dates = prints.map { $0.asset.creationDate ?? Date.distantPast }
        let pairs = TimeBuckets.candidatePairs(dates: dates, windowSeconds: 300)

        // Greedy grouping: union-find style
        var groupOf: [Int: Int] = [:]  // index → group representative index
        var groups: [Int: [Int]] = [:]  // rep index → members

        for (i, j) in pairs {
            let dist = FeaturePrintMath.distance(
                prints[i].data, count: prints[i].count,
                prints[j].data, count: prints[j].count
            )
            guard dist < 10.0 else { continue }

            let repI = groupOf[i] ?? i
            let repJ = groupOf[j] ?? j

            if repI == repJ { continue }

            // Merge smaller group into larger
            let membersI = groups[repI] ?? [i]
            let membersJ = groups[repJ] ?? [j]
            let mergedRep = repI
            let merged = membersI + membersJ
            groups[mergedRep] = merged
            for idx in merged { groupOf[idx] = mergedRep }
            groups.removeValue(forKey: repJ)
        }

        // Collect groups with > 1 member, score each for best shot
        var nearDupGroups: [DuplicateGroup] = []
        for (_, members) in groups where members.count > 1 {
            let groupAssets = members.map { prints[$0].asset }
            let scored = await BestShotScorer.scoredAssets(groupAssets)
            let bestID = scored.first?.asset.localIdentifier
            nearDupGroups.append(DuplicateGroup(assets: groupAssets, recommendedKeepID: bestID))
        }
        return nearDupGroups
    }

    // MARK: - Private Helpers

    /// Returns a PrintEntry: loads from cache if fresh, otherwise generates and caches.
    private func featurePrintEntry(for asset: PHAsset) async -> PrintEntry? {
        // Cache-first
        if let cached = await cache.cachedAnalysis(for: asset.localIdentifier, modificationDate: asset.modificationDate),
           let data = cached.featurePrint, let count = cached.featurePrintCount, count > 0 {
            return PrintEntry(asset: asset, data: data, count: count)
        }

        // Compute live
        guard let image = await AssetImageLoader.thumbnail(
            for: asset, targetSize: CGSize(width: 256, height: 256), allowNetwork: true
        ), let cgImage = image.cgImage else { return nil }

        do {
            // Extract data and count inside the detached task so only Sendable types
            // cross the actor boundary — VNFeaturePrintObservation is non-Sendable.
            let (printData, printCount) = try await Task.detached(priority: .userInitiated) {
                let request = VNGenerateImageFeaturePrintRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try handler.perform([request])
                guard let obs = request.results?.first as? VNFeaturePrintObservation else {
                    throw URLError(.unknown)
                }
                return (obs.data, obs.elementCount)
            }.value

            // Write through to cache
            await cache.upsert(
                CachedAnalysis(
                    modificationDate: asset.modificationDate,
                    featurePrint: printData,
                    featurePrintCount: printCount,
                    blurVariance: nil
                ),
                key: asset.localIdentifier
            )

            return PrintEntry(asset: asset, data: printData, count: printCount)
        } catch {
            return nil
        }
    }

    private static func sha256(for asset: PHAsset) async -> String? {
        guard let data = await AssetImageLoader.imageData(for: asset, allowNetwork: true) else { return nil }
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
}
