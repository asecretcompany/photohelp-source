import Photos
import Vision
import UIKit

/// Thread-safe actor for scanning screenshots with on-device OCR categorization.
/// Uses VNRecognizeTextRequest to sort screenshots into Receipts, Junk, and Uncategorized buckets.
/// All text analysis happens privately on-device — nothing leaves the phone.
actor ScreenshotEngine {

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

    private let ignoredStore = IgnoredAssetsStore.shared

    // MARK: - Scanning

    /// Scans all screenshots with OCR in a single pass, streaming results via callbacks.
    /// - Parameters:
    ///   - onItemFound: Called on each categorized screenshot.
    ///   - progressHandler: Called with (current, total) after each processed item.
    func scanScreenshots(
        onItemFound: @escaping @Sendable (CategorizedScreenshot) -> Void,
        progressHandler: @escaping @Sendable (Int, Int) -> Void
    ) async {
        // Use Apple's built-in Screenshots smart album — catches all screenshots
        // regardless of additional mediaSubtype flags (HDR, depth, etc.)
        let smartAlbums = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil
        )
        guard let screenshotAlbum = smartAlbums.firstObject else { return }

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let allScreenshots = PHAsset.fetchAssets(in: screenshotAlbum, options: fetchOptions)

        // Collect assets, filtering out ignored
        var assets: [PHAsset] = []
        for i in 0..<allScreenshots.count {
            let asset = allScreenshots.object(at: i)
            if !ignoredStore.isGroupIgnored([asset.localIdentifier], context: .screenshots) {
                assets.append(asset)
            }
        }

        guard !assets.isEmpty else { return }

        let maxConcurrent = 4
        var processedCount = 0

        await withTaskGroup(of: CategorizedScreenshot?.self) { group in
            // Swift 6: capture a per-iteration `let` element, not the mutable
            // `assets` array, inside the sending child-task closure.
            for asset in assets.prefix(maxConcurrent) {
                group.addTask { await self.processScreenshot(asset) }
            }

            var index = maxConcurrent

            for await result in group {
                if let result = result {
                    onItemFound(result)
                }

                processedCount += 1
                progressHandler(processedCount, assets.count)

                if index < assets.count {
                    let nextAsset = assets[index]
                    group.addTask { await self.processScreenshot(nextAsset) }
                    index += 1
                }
            }
        }
    }

    // MARK: - Ignore / Delete Helpers

    func ignoreScreenshot(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .screenshots)
    }

    var ignoredCount: Int {
        ignoredStore.ignoredCount(for: .screenshots)
    }

    func clearIgnored() {
        ignoredStore.clearAll(for: .screenshots)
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
