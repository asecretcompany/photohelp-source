import Photos
import Vision
import UIKit

/// Thread-safe engine for scanning screenshots with on-device OCR categorization.
/// Uses VNRecognizeTextRequest to sort screenshots into Receipts, Junk, and Uncategorized buckets.
/// All text analysis happens privately on-device — nothing leaves the phone.
@MainActor
class ScreenshotEngine: ObservableObject {

    // MARK: - Types

    enum Category: String, CaseIterable, Identifiable {
        case receipts = "Receipts"
        case junk = "Junk"
        case uncategorized = "Uncategorized"
        var id: String { rawValue }
    }

    struct CategorizedScreenshot: Identifiable {
        let id: String           // asset.localIdentifier
        let asset: PHAsset
        let category: Category
        let sizeInBytes: Int64
        let recognizedText: String  // for debugging / future search
    }

    // MARK: - Published State

    @Published var isScanning = false
    @Published var quickPassDone = false
    @Published var scanProgress: (current: Int, total: Int)?
    @Published var receipts: [CategorizedScreenshot] = []
    @Published var junk: [CategorizedScreenshot] = []
    @Published var uncategorized: [CategorizedScreenshot] = []
    @Published var totalScreenshotBytes: Int64 = 0
    @Published var ignoredCount = 0

    var scanTask: Task<Void, Never>?
    private var isCancelled = false

    private let ignoredStore = IgnoredAssetsStore.shared

    // MARK: - Scanning

    /// Scans ALL screenshots progressively: first 200 quickly, then the rest with a progress bar.
    func scanScreenshots() async {
        isScanning = true
        quickPassDone = false
        isCancelled = false
        scanProgress = nil
        receipts = []
        junk = []
        uncategorized = []
        totalScreenshotBytes = 0

        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "mediaSubtype == %d",
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let allScreenshots = PHAsset.fetchAssets(with: fetchOptions)
        let totalCount = allScreenshots.count

        guard totalCount > 0 else {
            isScanning = false
            quickPassDone = true
            return
        }

        scanProgress = (current: 0, total: totalCount)

        // Collect all screenshot assets, filtering out ignored ones
        var assets: [PHAsset] = []
        for i in 0..<totalCount {
            let asset = allScreenshots.object(at: i)
            if !ignoredStore.isGroupIgnored([asset.localIdentifier], context: .screenshots) {
                assets.append(asset)
            }
        }

        let quickPassLimit = min(200, assets.count)

        // Use bounded concurrency to prevent UI thread starvation (max 4 concurrent computations)
        let maxConcurrent = 4
        var processedCount = 0

        await withTaskGroup(of: CategorizedScreenshot?.self) { group in
            // Seed the initial tasks
            for i in 0..<min(maxConcurrent, assets.count) {
                group.addTask { [weak self] in
                    await self?.processScreenshot(assets[i])
                }
            }

            var index = maxConcurrent

            // As each finishes, append result to UI and schedule the next task
            for await result in group {
                if isCancelled { break }

                if let result = result {
                    self.appendResult(result)
                }
                
                processedCount += 1
                self.scanProgress = (current: processedCount, total: assets.count)

                // After first 200, flip quickPassDone so UI shows results + progress bar
                if processedCount == quickPassLimit && !self.quickPassDone {
                    self.quickPassDone = true
                }
                
                // Keep the UI tick fluid
                await Task.yield()

                if index < assets.count {
                    let nextAsset = assets[index]
                    group.addTask { [weak self] in
                        await self?.processScreenshot(nextAsset)
                    }
                    index += 1
                }
            }
        }

        ignoredCount = ignoredStore.ignoredCount(for: .screenshots)
        quickPassDone = true
        isScanning = false

        // Haptic on scan completion
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }

    /// Cancels the ongoing scan.
    func cancelScan() {
        isCancelled = true
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    private func appendResult(_ item: CategorizedScreenshot) {
        totalScreenshotBytes += item.sizeInBytes
        switch item.category {
        case .receipts:
            receipts.append(item)
            receipts.sort { $0.sizeInBytes > $1.sizeInBytes }
        case .junk:
            junk.append(item)
            junk.sort { $0.sizeInBytes > $1.sizeInBytes }
        case .uncategorized:
            uncategorized.append(item)
            uncategorized.sort { $0.sizeInBytes > $1.sizeInBytes }
        }
    }

    // MARK: - Ignore / Delete Helpers

    func ignoreScreenshot(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .screenshots)
        removeFromBuckets(asset)
        ignoredCount = ignoredStore.ignoredCount(for: .screenshots)
    }

    func clearIgnored() {
        ignoredStore.clearAll(for: .screenshots)
        ignoredCount = 0
    }

    /// Removes a deleted asset from the in-memory buckets instantly (no rescan needed).
    func removeFromBuckets(_ asset: PHAsset) {
        receipts.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
        junk.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
        uncategorized.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
    }

    // MARK: - Private: Per-Screenshot Processing

    /// Processes a single screenshot: gets its size and runs OCR to categorize it.
    private nonisolated func processScreenshot(_ asset: PHAsset) async -> CategorizedScreenshot? {
        // Get file size via KVC (same pattern as SpaceSaverEngine — no iCloud download)
        let resources = PHAssetResource.assetResources(for: asset)
        let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
            if let size = resource.value(forKey: "fileSize") as? Int64 {
                total += size
            }
        }

        // Request a 512x512 thumbnail for OCR (screenshots have small text)
        guard let image = await requestThumbnail(for: asset, size: CGSize(width: 512, height: 512)) else {
            return CategorizedScreenshot(
                id: asset.localIdentifier,
                asset: asset,
                category: .uncategorized,
                sizeInBytes: totalBytes,
                recognizedText: ""
            )
        }

        // Run OCR
        let recognizedText = await performOCR(on: image)
        let category = categorize(text: recognizedText)

        return CategorizedScreenshot(
            id: asset.localIdentifier,
            asset: asset,
            category: category,
            sizeInBytes: totalBytes,
            recognizedText: recognizedText
        )
    }

    /// Requests a thumbnail image from PhotoKit at the specified size.
    private nonisolated func requestThumbnail(for asset: PHAsset, size: CGSize) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false  // Don't trigger iCloud downloads
            options.deliveryMode = .fastFormat
            options.isSynchronous = false
            options.resizeMode = .fast

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                // Only accept the final image (ignore degraded placeholder)
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded {
                    continuation.resume(returning: image)
                }
            }
        }
    }

    /// Runs VNRecognizeTextRequest on a UIImage and returns the concatenated recognized text.
    private nonisolated func performOCR(on image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }

        return await withCheckedContinuation { continuation in
            // Offload synchronous Vision perform() call natively off the Swift task pool
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest { request, error in
                    guard let observations = request.results as? [VNRecognizedTextObservation], error == nil else {
                        continuation.resume(returning: "")
                        return
                    }

                    let text = observations
                        .compactMap { $0.topCandidates(1).first?.string }
                        .joined(separator: " ")

                    continuation.resume(returning: text)
                }
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: "")
                }
            }
        }
    }

    // MARK: - Categorization Heuristics

    /// Categorizes a screenshot based on its OCR text content.
    /// - Receipts/Documents: dollar amounts, "total", "order", "confirmation", high text density
    /// - Junk/Memes: very little text, or social media UI patterns
    /// - Uncategorized: everything else
    private nonisolated func categorize(text: String) -> Category {
        let lowered = text.lowercased()
        let wordCount = text.split(separator: " ").count

        // Receipt / Document signals
        let receiptPatterns = [
            "$", "total", "subtotal", "tax", "order #", "order number",
            "confirmation", "receipt", "invoice", "payment", "shipping",
            "billing", "amount due", "card ending", "transaction",
            "purchase", "qty", "quantity", "item total"
        ]
        let receiptMatches = receiptPatterns.filter { lowered.contains($0) }.count

        // High confidence: multiple receipt signals or dollar amount + any receipt word
        if receiptMatches >= 2 || (lowered.contains("$") && receiptMatches >= 1) {
            return .receipts
        }

        // Document signals (not receipts but still worth keeping)
        let documentPatterns = [
            "address", "phone", "email", "date:", "name:",
            "appointment", "prescription", "doctor", "hospital",
            "flight", "booking", "reservation", "itinerary",
            "password", "username", "account", "reference"
        ]
        let documentMatches = documentPatterns.filter { lowered.contains($0) }.count
        if documentMatches >= 2 || (wordCount > 50 && documentMatches >= 1) {
            return .receipts  // Documents go in the "keep" bucket
        }

        // Junk / Meme signals: very little text content
        if wordCount <= 5 {
            return .junk
        }

        // Social media UI clutter
        let socialPatterns = [
            "retweet", "like", "follow", "share", "comment",
            "views", "subscribers", "❤️", "👍", "😂",
            "tiktok", "instagram", "snapchat", "facebook"
        ]
        let socialMatches = socialPatterns.filter { lowered.contains($0) }.count
        if socialMatches >= 2 {
            return .junk
        }

        return .uncategorized
    }
}
