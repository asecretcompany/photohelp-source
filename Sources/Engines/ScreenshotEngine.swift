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
    @Published var scanProgress: (current: Int, total: Int)?
    @Published var receipts: [CategorizedScreenshot] = []
    @Published var junk: [CategorizedScreenshot] = []
    @Published var uncategorized: [CategorizedScreenshot] = []
    @Published var totalScreenshotBytes: Int64 = 0
    @Published var ignoredCount = 0

    private let ignoredStore = IgnoredAssetsStore.shared

    // MARK: - Scanning

    /// Scans ALL screenshots in the library, categorizes them via on-device OCR.
    func scanScreenshots() async {
        isScanning = true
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

        // Process in batches of 20 to avoid memory pressure
        let batchSize = 20
        var allResults: [CategorizedScreenshot] = []
        var processedCount = 0

        for batchStart in stride(from: 0, to: assets.count, by: batchSize) {
            let batchEnd = min(batchStart + batchSize, assets.count)
            let batch = Array(assets[batchStart..<batchEnd])

            let batchResults = await withTaskGroup(of: CategorizedScreenshot?.self) { group in
                for asset in batch {
                    group.addTask { [weak self] in
                        await self?.processScreenshot(asset)
                    }
                }

                var results: [CategorizedScreenshot] = []
                for await result in group {
                    if let result = result {
                        results.append(result)
                    }
                }
                return results
            }

            allResults.append(contentsOf: batchResults)
            processedCount += batch.count
            scanProgress = (current: processedCount, total: totalCount)
        }

        // Sort each bucket by size (largest first) and assign to published properties
        var receiptsBucket: [CategorizedScreenshot] = []
        var junkBucket: [CategorizedScreenshot] = []
        var uncategorizedBucket: [CategorizedScreenshot] = []
        var totalBytes: Int64 = 0

        for item in allResults {
            totalBytes += item.sizeInBytes
            switch item.category {
            case .receipts:
                receiptsBucket.append(item)
            case .junk:
                junkBucket.append(item)
            case .uncategorized:
                uncategorizedBucket.append(item)
            }
        }

        receipts = receiptsBucket.sorted { $0.sizeInBytes > $1.sizeInBytes }
        junk = junkBucket.sorted { $0.sizeInBytes > $1.sizeInBytes }
        uncategorized = uncategorizedBucket.sorted { $0.sizeInBytes > $1.sizeInBytes }
        totalScreenshotBytes = totalBytes
        ignoredCount = ignoredStore.ignoredCount(for: .screenshots)
        isScanning = false

        // Haptic on scan completion
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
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
