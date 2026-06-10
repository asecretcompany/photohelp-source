import Photos
import AVFoundation
import UIKit

/// Thread-safe actor for on-device video compression.
/// Transcodes videos to lower resolutions using AVAssetExportSession.
/// Processes videos sequentially to respect disk space constraints.
actor CompressionEngine {

    // MARK: - Types

    enum CompressionQuality: String, CaseIterable, Identifiable {
        case good = "Good (720p)"
        case better = "Better (1080p)"
        case best = "Best (4K, lower bitrate)"

        var id: String { rawValue }

        var exportPreset: String {
            switch self {
            case .good: return AVAssetExportPreset1280x720
            case .better: return AVAssetExportPreset1920x1080
            case .best: return AVAssetExportPresetHighestQuality
            }
        }

        /// Approximate target bitrate in bits per second for size estimation.
        var estimatedBitrate: Double {
            switch self {
            case .good: return 5_000_000      // ~5 Mbps for 720p
            case .better: return 10_000_000   // ~10 Mbps for 1080p
            case .best: return 25_000_000     // ~25 Mbps for re-encoded 4K
            }
        }

        var shortLabel: String {
            switch self {
            case .good: return "720p"
            case .better: return "1080p"
            case .best: return "4K"
            }
        }
    }

    struct CompressionPreview {
        let asset: PHAsset
        let originalBytes: Int64
        let qualityEstimates: [CompressionQuality: Int64]
        let originalResolution: String
        let duration: TimeInterval

        func estimatedBytes(for quality: CompressionQuality) -> Int64 {
            qualityEstimates[quality] ?? originalBytes
        }

        func savingsBytes(for quality: CompressionQuality) -> Int64 {
            max(0, originalBytes - estimatedBytes(for: quality))
        }

        func savingsPercent(for quality: CompressionQuality) -> Int {
            guard originalBytes > 0 else { return 0 }
            return Int((Double(savingsBytes(for: quality)) / Double(originalBytes)) * 100)
        }
    }

    enum CompressionState: Equatable {
        case idle
        case estimating
        case compressing(progress: Float, currentIndex: Int, totalCount: Int)
        case replacing
        case completed(savedBytes: Int64)
        case error(String)
    }

    // MARK: - Cumulative Stats

    private static let totalBytesSavedKey = "compression_total_bytes_saved"

    var totalBytesSavedAllTime: Int64 {
        Int64(UserDefaults.standard.integer(forKey: Self.totalBytesSavedKey))
    }

    private func addToTotalBytesSaved(_ bytes: Int64) {
        let current = totalBytesSavedAllTime
        UserDefaults.standard.set(Int(current + bytes), forKey: Self.totalBytesSavedKey)
    }

    // MARK: - Estimation

    /// Estimates compressed sizes for all quality levels without transcoding.
    func estimateCompression(for asset: PHAsset) async -> CompressionPreview? {
        let resources = PHAssetResource.assetResources(for: asset)
        let originalBytes = resources.reduce(into: Int64(0)) { total, resource in
            if let size = resource.value(forKey: "fileSize") as? Int64 {
                total += size
            }
        }

        guard originalBytes > 0 else { return nil }

        let duration = asset.duration
        let width = asset.pixelWidth
        let height = asset.pixelHeight
        let resolution = "\(width)×\(height)"

        // Estimate compressed sizes based on bitrate × duration
        var estimates: [CompressionQuality: Int64] = [:]
        for quality in CompressionQuality.allCases {
            let estimatedBytes = Int64(quality.estimatedBitrate * duration / 8.0)
            // Don't estimate larger than original
            estimates[quality] = min(estimatedBytes, originalBytes)
        }

        return CompressionPreview(
            asset: asset,
            originalBytes: originalBytes,
            qualityEstimates: estimates,
            originalResolution: resolution,
            duration: duration
        )
    }

    // MARK: - Compression

    /// Compresses a batch of videos sequentially (one at a time to respect disk space).
    /// Returns the total bytes saved across all successful compressions.
    func compressVideos(
        _ assets: [PHAsset],
        targetQuality: CompressionQuality,
        progressHandler: @escaping @Sendable (Float, Int, Int) -> Void
    ) async -> Result<Int64, Error> {
        var totalSaved: Int64 = 0

        for (index, asset) in assets.enumerated() {
            // Check disk space before each video
            if let error = checkDiskSpace(for: asset) {
                return .failure(error)
            }

            let result = await compressSingleVideo(
                asset,
                targetQuality: targetQuality
            ) { progress in
                progressHandler(progress, index, assets.count)
            }

            switch result {
            case .success(let savedBytes):
                totalSaved += savedBytes
                addToTotalBytesSaved(savedBytes)
            case .failure(let error):
                // If one fails, return the error but keep bytes saved so far
                if totalSaved > 0 {
                    // Partial success — some videos were compressed
                    return .success(totalSaved)
                }
                return .failure(error)
            }
        }

        return .success(totalSaved)
    }

    /// Compresses a single video and saves it to the photo library WITHOUT deleting the original.
    /// The caller is responsible for deleting the original after the user confirms.
    func compressAndSave(
        _ asset: PHAsset,
        targetQuality: CompressionQuality,
        progressHandler: @escaping @Sendable (Float, Int, Int) -> Void
    ) async -> Result<Int64, Error> {
        if let error = checkDiskSpace(for: asset) {
            return .failure(error)
        }

        let result = await compressAndSaveOnly(
            asset,
            targetQuality: targetQuality
        ) { progress in
            progressHandler(progress, 0, 1)
        }

        switch result {
        case .success(let savedBytes):
            addToTotalBytesSaved(savedBytes)
            return .success(savedBytes)
        case .failure(let error):
            return .failure(error)
        }
    }

    // MARK: - Two-Step Compression (export → delete → transcode)

    /// Exports the original video to a temp file. Caller owns the returned URL and must clean it up.
    func exportOriginal(asset: PHAsset) async -> URL? {
        return await exportVideoToTemp(asset: asset)
    }

    /// Transcodes an already-exported temp file and saves the result to the photo library.
    /// The caller should have already deleted the original (or obtained user consent).
    func compressFromExportedFile(
        _ inputURL: URL,
        originalAsset: PHAsset,
        targetQuality: CompressionQuality,
        progressHandler: @escaping @Sendable (Float) -> Void
    ) async -> Result<Int64, Error> {
        let originalSize = (try? FileManager.default.attributesOfItem(atPath: inputURL.path)[.size] as? Int64) ?? 0

        let tempOutputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("compressed_\(UUID().uuidString).mov")

        defer {
            try? FileManager.default.removeItem(at: tempOutputURL)
        }

        let avAsset = AVURLAsset(url: inputURL)

        guard let exportSession = AVAssetExportSession(
            asset: avAsset,
            presetName: targetQuality.exportPreset
        ) else {
            return .failure(CompressionError.exportSessionCreationFailed)
        }

        exportSession.outputURL = tempOutputURL
        exportSession.outputFileType = .mov
        exportSession.shouldOptimizeForNetworkUse = true

        // Monitor progress. Swift 6: the task must not capture the non-Sendable
        // export session, so capture its Sendable `states` async sequence instead.
        let exportStates = exportSession.states(updateInterval: 0.25)
        let progressTask = Task {
            for await state in exportStates {
                if case .exporting(let progress) = state {
                    progressHandler(Float(progress.fractionCompleted))
                }
            }
        }

        await exportSession.export()
        progressTask.cancel()

        guard exportSession.status == .completed else {
            let errorMsg = exportSession.error?.localizedDescription ?? "Unknown export error"
            return .failure(CompressionError.transcodingFailed(errorMsg))
        }

        let compressedSize = (try? FileManager.default.attributesOfItem(atPath: tempOutputURL.path)[.size] as? Int64) ?? 0

        guard compressedSize > 0, compressedSize < originalSize else {
            return .failure(CompressionError.noSavings)
        }

        let savedBytes = originalSize - compressedSize

        // Save compressed video to photo library
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: tempOutputURL, options: nil)
                request.creationDate = originalAsset.creationDate
                request.location = originalAsset.location
            }
        } catch {
            return .failure(CompressionError.saveFailed(error.localizedDescription))
        }

        addToTotalBytesSaved(savedBytes)
        return .success(savedBytes)
    }

    // MARK: - Private: Single Video Compression

    private func compressSingleVideo(
        _ asset: PHAsset,
        targetQuality: CompressionQuality,
        progressHandler: @escaping @Sendable (Float) -> Void
    ) async -> Result<Int64, Error> {
        // 1. Export the original video to a temp file
        guard let tempInputURL = await exportVideoToTemp(asset: asset) else {
            return .failure(CompressionError.exportFailed)
        }

        defer {
            try? FileManager.default.removeItem(at: tempInputURL)
        }

        let originalSize = (try? FileManager.default.attributesOfItem(atPath: tempInputURL.path)[.size] as? Int64) ?? 0

        // 2. Transcode to the target quality
        let tempOutputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("compressed_\(UUID().uuidString).mov")

        defer {
            try? FileManager.default.removeItem(at: tempOutputURL)
        }

        let avAsset = AVURLAsset(url: tempInputURL)

        guard let exportSession = AVAssetExportSession(
            asset: avAsset,
            presetName: targetQuality.exportPreset
        ) else {
            return .failure(CompressionError.exportSessionCreationFailed)
        }

        exportSession.outputURL = tempOutputURL
        exportSession.outputFileType = .mov
        exportSession.shouldOptimizeForNetworkUse = true

        // Monitor progress. Swift 6: the task must not capture the non-Sendable
        // export session, so capture its Sendable `states` async sequence instead.
        let exportStates = exportSession.states(updateInterval: 0.25)
        let progressTask = Task {
            for await state in exportStates {
                if case .exporting(let progress) = state {
                    progressHandler(Float(progress.fractionCompleted))
                }
            }
        }

        // 3. Run the export
        await exportSession.export()
        progressTask.cancel()

        guard exportSession.status == .completed else {
            let errorMsg = exportSession.error?.localizedDescription ?? "Unknown export error"
            return .failure(CompressionError.transcodingFailed(errorMsg))
        }

        let compressedSize = (try? FileManager.default.attributesOfItem(atPath: tempOutputURL.path)[.size] as? Int64) ?? 0

        // Sanity check: don't replace if compressed is larger
        guard compressedSize > 0, compressedSize < originalSize else {
            return .failure(CompressionError.noSavings)
        }

        let savedBytes = originalSize - compressedSize

        // 4. Save compressed video to photo library
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: tempOutputURL, options: nil)
                // Copy creation date from original
                request.creationDate = asset.creationDate
                request.location = asset.location
            }
        } catch {
            return .failure(CompressionError.saveFailed(error.localizedDescription))
        }

        // 5. Delete the original (routes to Recently Deleted for 30-day safety net)
        let deleteSuccess = await MainActor.run {
            Task {
                await DeletionEngine.deleteAssetsSafely(assetsToDelete: [asset])
            }
        }
        _ = await deleteSuccess.value

        return .success(savedBytes)
    }

    /// Compresses and saves to photo library WITHOUT deleting the original.
    private func compressAndSaveOnly(
        _ asset: PHAsset,
        targetQuality: CompressionQuality,
        progressHandler: @escaping @Sendable (Float) -> Void
    ) async -> Result<Int64, Error> {
        // 1. Export the original video to a temp file
        guard let tempInputURL = await exportVideoToTemp(asset: asset) else {
            return .failure(CompressionError.exportFailed)
        }

        defer {
            try? FileManager.default.removeItem(at: tempInputURL)
        }

        let originalSize = (try? FileManager.default.attributesOfItem(atPath: tempInputURL.path)[.size] as? Int64) ?? 0

        // 2. Transcode to the target quality
        let tempOutputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("compressed_\(UUID().uuidString).mov")

        defer {
            try? FileManager.default.removeItem(at: tempOutputURL)
        }

        let avAsset = AVURLAsset(url: tempInputURL)

        guard let exportSession = AVAssetExportSession(
            asset: avAsset,
            presetName: targetQuality.exportPreset
        ) else {
            return .failure(CompressionError.exportSessionCreationFailed)
        }

        exportSession.outputURL = tempOutputURL
        exportSession.outputFileType = .mov
        exportSession.shouldOptimizeForNetworkUse = true

        // Monitor progress. Swift 6: the task must not capture the non-Sendable
        // export session, so capture its Sendable `states` async sequence instead.
        let exportStates = exportSession.states(updateInterval: 0.25)
        let progressTask = Task {
            for await state in exportStates {
                if case .exporting(let progress) = state {
                    progressHandler(Float(progress.fractionCompleted))
                }
            }
        }

        // 3. Run the export
        await exportSession.export()
        progressTask.cancel()

        guard exportSession.status == .completed else {
            let errorMsg = exportSession.error?.localizedDescription ?? "Unknown export error"
            return .failure(CompressionError.transcodingFailed(errorMsg))
        }

        let compressedSize = (try? FileManager.default.attributesOfItem(atPath: tempOutputURL.path)[.size] as? Int64) ?? 0

        // Sanity check: don't replace if compressed is larger
        guard compressedSize > 0, compressedSize < originalSize else {
            return .failure(CompressionError.noSavings)
        }

        let savedBytes = originalSize - compressedSize

        // 4. Save compressed video to photo library (no delete — caller handles that)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: tempOutputURL, options: nil)
                // Copy creation date from original
                request.creationDate = asset.creationDate
                request.location = asset.location
            }
        } catch {
            return .failure(CompressionError.saveFailed(error.localizedDescription))
        }

        return .success(savedBytes)
    }

    // MARK: - Private: Video Export

    /// Exports the original PHAsset video data to a temp file.
    private func exportVideoToTemp(asset: PHAsset) async -> URL? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let videoResource = resources.first(where: { $0.type == .video || $0.type == .fullSizeVideo }) else {
            return nil
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("original_\(UUID().uuidString).\(videoResource.uniformTypeIdentifier.contains("quicktime") ? "mov" : "mp4")")

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true  // Allow iCloud download for compression

        do {
            try await PHAssetResourceManager.default().writeData(for: videoResource, toFile: tempURL, options: options)
            return tempURL
        } catch {
            return nil
        }
    }

    // MARK: - Private: Disk Space Check

    /// Returns an error if there isn't enough disk space for the video, nil if OK.
    private func checkDiskSpace(for asset: PHAsset) -> Error? {
        let resources = PHAssetResource.assetResources(for: asset)
        let videoBytes = resources.reduce(into: Int64(0)) { total, resource in
            if let size = resource.value(forKey: "fileSize") as? Int64 {
                total += size
            }
        }

        // Need roughly 2x the video size (original export + compressed output)
        let requiredSpace = videoBytes * 2

        do {
            let attributes = try FileManager.default.attributesOfFileSystem(
                forPath: NSTemporaryDirectory()
            )
            if let freeSpace = attributes[.systemFreeSize] as? Int64 {
                if freeSpace < requiredSpace {
                    let formatter = ByteCountFormatter()
                    formatter.countStyle = .file
                    let needed = formatter.string(fromByteCount: requiredSpace)
                    let available = formatter.string(fromByteCount: freeSpace)
                    return CompressionError.insufficientDiskSpace(
                        needed: needed,
                        available: available
                    )
                }
            }
        } catch {
            // Can't check — proceed anyway
        }

        return nil
    }

    // MARK: - Errors

    enum CompressionError: LocalizedError {
        case exportFailed
        case exportSessionCreationFailed
        case transcodingFailed(String)
        case noSavings
        case saveFailed(String)
        case insufficientDiskSpace(needed: String, available: String)

        var errorDescription: String? {
            switch self {
            case .exportFailed:
                return "Could not export the original video."
            case .exportSessionCreationFailed:
                return "Could not create the compression session. This video format may not be supported."
            case .transcodingFailed(let detail):
                return "Compression failed: \(detail)"
            case .noSavings:
                return "The compressed video is the same size or larger than the original. No changes were made."
            case .saveFailed(let detail):
                return "Could not save the compressed video: \(detail)"
            case .insufficientDiskSpace(let needed, let available):
                return "Not enough free space. This video needs approximately \(needed) of temporary space, but only \(available) is available. Free up some space and try again."
            }
        }
    }
}
