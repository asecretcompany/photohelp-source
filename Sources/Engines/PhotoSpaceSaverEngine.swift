import Photos
import UIKit
import UniformTypeIdentifiers

/// Thread-safe actor for finding and optimizing space-wasting photos.
/// Detects ProRAW, Live Photos, Burst groups, and JPEG photos that can be optimized.
actor PhotoSpaceSaverEngine {

    // MARK: - Types

    struct SizedAsset: Identifiable, Sendable {
        let id: String
        let asset: PHAsset
        let sizeInBytes: Int64
        /// For Live Photos, the size of just the paired video component
        let videoComponentBytes: Int64
    }

    struct BurstGroup: Identifiable, Sendable {
        let id: String  // burstIdentifier
        let assets: [SizedAsset]
        let representativeAsset: PHAsset
        let recommendedKeepAsset: PHAsset  // autoPick or representative
        let totalSizeBytes: Int64
        let keepSizeBytes: Int64

        var extrasCount: Int { assets.count - 1 }
        var savingsBytes: Int64 { totalSizeBytes - keepSizeBytes }
    }

    struct PhotoSpaceReport: Sendable {
        var rawPhotos: [SizedAsset] = []
        var livePhotos: [SizedAsset] = []
        var burstGroups: [BurstGroup] = []
        var jpegPhotos: [SizedAsset] = []

        var totalSavingsEstimate: Int64 {
            rawSavings + liveSavings + burstSavings + jpegSavings
        }

        var rawSavings: Int64 {
            // ~85% savings from ProRAW → HEIF
            rawPhotos.reduce(Int64(0)) { $0 + Int64(Double($1.sizeInBytes) * 0.85) }
        }

        var liveSavings: Int64 {
            livePhotos.reduce(Int64(0)) { $0 + $1.videoComponentBytes }
        }

        var burstSavings: Int64 {
            burstGroups.reduce(Int64(0)) { $0 + $1.savingsBytes }
        }

        var jpegSavings: Int64 {
            // ~45% savings from JPEG → HEIF
            jpegPhotos.reduce(Int64(0)) { $0 + Int64(Double($1.sizeInBytes) * 0.45) }
        }

        var isEmpty: Bool {
            rawPhotos.isEmpty && livePhotos.isEmpty && burstGroups.isEmpty && jpegPhotos.isEmpty
        }

        var totalCount: Int {
            rawPhotos.count + livePhotos.count + burstGroups.count + jpegPhotos.count
        }
    }

    enum OptimizeError: LocalizedError {
        case exportFailed
        case saveFailed(String)
        case noSavings

        var errorDescription: String? {
            switch self {
            case .exportFailed: return "Could not export the original photo."
            case .saveFailed(let detail): return "Could not save the optimized photo: \(detail)"
            case .noSavings: return "The optimized photo is the same size or larger. No changes were made."
            }
        }
    }

    // MARK: - Properties

    private let ignoredStore = IgnoredAssetsStore.shared

    // MARK: - Progressive Scan

    /// Scans photos progressively — calls onUpdate with partial results.
    /// First 200 photos are scanned quickly, then the rest with progress.
    func scanProgressively(
        onUpdate: @escaping @Sendable (PhotoSpaceReport, Int, Int) -> Void
    ) async -> PhotoSpaceReport {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let allPhotos = PHAsset.fetchAssets(with: fetchOptions)
        let totalCount = allPhotos.count

        guard totalCount > 0 else {
            let empty = PhotoSpaceReport()
            onUpdate(empty, 0, 0)
            return empty
        }

        var report = PhotoSpaceReport()
        var seenBurstIDs = Set<String>()

        for i in 0..<totalCount {
            let asset = allPhotos.object(at: i)
            classifyAsset(asset, into: &report, seenBurstIDs: &seenBurstIDs)

            // Send update at key checkpoints
            let scanned = i + 1
            if scanned == min(200, totalCount) || scanned % 500 == 0 || scanned == totalCount {
                let snapshot = report
                onUpdate(snapshot, scanned, totalCount)
            }

            // Yield periodically to keep UI responsive
            if i % 50 == 0 {
                await Task.yield()
            }
        }

        return report
    }

    // MARK: - Classification

    private func classifyAsset(
        _ asset: PHAsset,
        into report: inout PhotoSpaceReport,
        seenBurstIDs: inout Set<String>
    ) {
        let resources = PHAssetResource.assetResources(for: asset)
        let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
            if let size = resource.value(forKey: "fileSize") as? Int64 {
                total += size
            }
        }

        guard totalBytes > 0 else { return }

        let assetID = asset.localIdentifier

        // 1. Check for ProRAW/DNG
        let hasRaw = resources.contains { resource in
            if let utType = UTType(resource.uniformTypeIdentifier) {
                return utType.conforms(to: .rawImage)
            }
            return false
        }

        if hasRaw && !ignoredStore.isGroupIgnored([assetID], context: .photoRaw) {
            report.rawPhotos.append(SizedAsset(
                id: assetID, asset: asset, sizeInBytes: totalBytes, videoComponentBytes: 0
            ))
            return  // Don't double-classify
        }

        // 2. Check for Live Photo
        if asset.mediaSubtypes.contains(.photoLive) {
            let videoBytes = resources
                .filter { $0.type == .pairedVideo }
                .reduce(into: Int64(0)) { total, resource in
                    if let size = resource.value(forKey: "fileSize") as? Int64 {
                        total += size
                    }
                }

            if videoBytes > 0 && !ignoredStore.isGroupIgnored([assetID], context: .photoLive) {
                report.livePhotos.append(SizedAsset(
                    id: assetID, asset: asset, sizeInBytes: totalBytes, videoComponentBytes: videoBytes
                ))
            }
            return  // Don't also classify as JPEG
        }

        // 3. Check for Burst
        if let burstID = asset.burstIdentifier {
            // Only process each burst group once
            guard !seenBurstIDs.contains(burstID) else { return }
            seenBurstIDs.insert(burstID)

            if !ignoredStore.isGroupIgnored([burstID], context: .photoBurst) {
                let burstGroup = buildBurstGroup(burstID: burstID)
                if let group = burstGroup, group.assets.count > 1 {
                    report.burstGroups.append(group)
                }
            }
            return
        }

        // 4. Check for JPEG (not HEIF)
        let isJPEG = resources.contains { resource in
            if let utType = UTType(resource.uniformTypeIdentifier) {
                return utType.conforms(to: .jpeg)
            }
            return false
        }
        let isHEIF = resources.contains { resource in
            if let utType = UTType(resource.uniformTypeIdentifier) {
                return utType.conforms(to: .heif) || utType.conforms(to: .heic)
            }
            return false
        }

        if isJPEG && !isHEIF && !ignoredStore.isGroupIgnored([assetID], context: .photoJPEG) {
            report.jpegPhotos.append(SizedAsset(
                id: assetID, asset: asset, sizeInBytes: totalBytes, videoComponentBytes: 0
            ))
        }
    }

    private func buildBurstGroup(burstID: String) -> BurstGroup? {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        let burstAssets = PHAsset.fetchAssets(withBurstIdentifier: burstID, options: options)

        guard burstAssets.count > 1 else { return nil }

        var sizedAssets: [SizedAsset] = []
        var recommendedAsset: PHAsset?
        var representativeAsset: PHAsset?

        for i in 0..<burstAssets.count {
            let asset = burstAssets.object(at: i)
            let resources = PHAssetResource.assetResources(for: asset)
            let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
                if let size = resource.value(forKey: "fileSize") as? Int64 {
                    total += size
                }
            }

            sizedAssets.append(SizedAsset(
                id: asset.localIdentifier, asset: asset, sizeInBytes: totalBytes, videoComponentBytes: 0
            ))

            // Track the auto-picked and representative assets
            if asset.burstSelectionTypes.contains(.autoPick) {
                recommendedAsset = asset
            }
            if asset.representsBurst {
                representativeAsset = asset
            }
        }

        // TODO: Phase 4 — run BestShotScorer.scoredAssets here once buildBurstGroup is made async
        let keepAsset = recommendedAsset ?? representativeAsset ?? burstAssets.firstObject!
        let totalSize = sizedAssets.reduce(Int64(0)) { $0 + $1.sizeInBytes }
        let keepSize = sizedAssets.first(where: { $0.asset.localIdentifier == keepAsset.localIdentifier })?.sizeInBytes ?? 0

        return BurstGroup(
            id: burstID,
            assets: sizedAssets,
            representativeAsset: representativeAsset ?? burstAssets.firstObject!,
            recommendedKeepAsset: keepAsset,
            totalSizeBytes: totalSize,
            keepSizeBytes: keepSize
        )
    }

    // MARK: - Optimization: ProRAW → HEIF

    /// Converts a ProRAW/DNG photo to HEIF. Returns saved bytes.
    func convertRawToHEIF(asset: PHAsset) async -> Result<Int64, Error> {
        let originalSize = getAssetSize(asset)

        // Request the rendered image data (this applies the ProRAW processing pipeline)
        guard let imageData = await requestImageData(for: asset) else {
            return .failure(OptimizeError.exportFailed)
        }

        guard let heifData = ImageReencoder.heifData(from: imageData) else {
            return .failure(OptimizeError.saveFailed("HEIF encoding failed"))
        }

        guard Int64(heifData.count) < originalSize else {
            return .failure(OptimizeError.noSavings)
        }

        let savedBytes = originalSize - Int64(heifData.count)

        // Save to photo library, capturing placeholder for album restoration
        var placeholder: PHObjectPlaceholder?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: heifData, options: nil)
                request.creationDate = asset.creationDate
                request.location = asset.location
                request.isFavorite = asset.isFavorite
                placeholder = request.placeholderForCreatedAsset
            }
        } catch {
            return .failure(OptimizeError.saveFailed(error.localizedDescription))
        }

        // Restore album membership for the new asset
        if let localID = placeholder?.localIdentifier {
            let result = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
            if let newAsset = result.firstObject {
                await ImageReencoder.add(newAsset, toAlbumsOf: asset)
            }
        }

        return .success(savedBytes)
    }

    // MARK: - Optimization: Strip Live Photo Video

    /// Strips the video component from a Live Photo, keeping only the still.
    func stripLivePhotoVideo(asset: PHAsset) async -> Result<Int64, Error> {
        let resources = PHAssetResource.assetResources(for: asset)
        let videoBytes = resources
            .filter { $0.type == .pairedVideo }
            .reduce(into: Int64(0)) { total, resource in
                if let size = resource.value(forKey: "fileSize") as? Int64 {
                    total += size
                }
            }

        guard videoBytes > 0 else {
            return .failure(OptimizeError.noSavings)
        }

        // Request the still image data
        guard let imageData = await requestImageData(for: asset) else {
            return .failure(OptimizeError.exportFailed)
        }

        // Save as a new still photo, capturing placeholder for album restoration
        var placeholder: PHObjectPlaceholder?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: imageData, options: nil)
                request.creationDate = asset.creationDate
                request.location = asset.location
                request.isFavorite = asset.isFavorite
                placeholder = request.placeholderForCreatedAsset
            }
        } catch {
            return .failure(OptimizeError.saveFailed(error.localizedDescription))
        }

        // Restore album membership for the new asset
        if let localID = placeholder?.localIdentifier {
            let result = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
            if let newAsset = result.firstObject {
                await ImageReencoder.add(newAsset, toAlbumsOf: asset)
            }
        }

        return .success(videoBytes)
    }

    // MARK: - Optimization: JPEG → HEIF

    /// Converts a JPEG photo to HEIF format. Returns saved bytes.
    func convertJPEGToHEIF(asset: PHAsset) async -> Result<Int64, Error> {
        let originalSize = getAssetSize(asset)

        guard let imageData = await requestImageData(for: asset) else {
            return .failure(OptimizeError.exportFailed)
        }

        guard let heifData = ImageReencoder.heifData(from: imageData) else {
            return .failure(OptimizeError.saveFailed("HEIF encoding failed"))
        }

        guard Int64(heifData.count) < originalSize else {
            return .failure(OptimizeError.noSavings)
        }

        let savedBytes = originalSize - Int64(heifData.count)

        // Save to photo library, capturing placeholder for album restoration
        var placeholder: PHObjectPlaceholder?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: heifData, options: nil)
                request.creationDate = asset.creationDate
                request.location = asset.location
                request.isFavorite = asset.isFavorite
                placeholder = request.placeholderForCreatedAsset
            }
        } catch {
            return .failure(OptimizeError.saveFailed(error.localizedDescription))
        }

        // Restore album membership for the new asset
        if let localID = placeholder?.localIdentifier {
            let result = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
            if let newAsset = result.firstObject {
                await ImageReencoder.add(newAsset, toAlbumsOf: asset)
            }
        }

        return .success(savedBytes)
    }

    // MARK: - Batch Delete

    /// Deletes an array of original assets in a single batched call.
    /// Returns true if the user approved the deletion.
    func batchDelete(assets: [PHAsset]) async -> Bool {
        await DeletionEngine.deleteAssetsSafely(assetsToDelete: assets)
    }

    // MARK: - Ignore Management

    func ignoreAsset(_ assetID: String, context: IgnoredAssetsStore.Context) {
        ignoredStore.ignoreGroup([assetID], context: context)
    }

    func ignoredCount(for context: IgnoredAssetsStore.Context) -> Int {
        ignoredStore.ignoredCount(for: context)
    }

    func clearIgnored(for context: IgnoredAssetsStore.Context) {
        ignoredStore.clearAll(for: context)
    }

    // MARK: - Helpers

    private func getAssetSize(_ asset: PHAsset) -> Int64 {
        let resources = PHAssetResource.assetResources(for: asset)
        return resources.reduce(into: Int64(0)) { total, resource in
            if let size = resource.value(forKey: "fileSize") as? Int64 {
                total += size
            }
        }
    }

    private func requestImageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.isSynchronous = false

            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
