import Photos
import Vision
import CoreImage
import UIKit

/// Thread-safe actor for detecting objectively "bad" photos: blurry shots, eyes-closed shots,
/// junk/utility images, accidental captures, and smudged lens photos.
/// All analysis happens 100% on-device — nothing leaves the phone.
actor QualityEngine {

    // MARK: - Types

    enum IssueType: Equatable {
        case blurry(severity: BlurrySeverity)
        case eyesClosed(faceCount: Int)
        case junkUtility(labels: [String])   // utility/meme/junk images
        case accidental                       // likely taken by accident
        case smudged(confidence: Float)       // lens smudge detected

        static func == (lhs: IssueType, rhs: IssueType) -> Bool {
            switch (lhs, rhs) {
            case (.blurry(let a), .blurry(let b)): return a == b
            case (.eyesClosed(let a), .eyesClosed(let b)): return a == b
            case (.junkUtility(let a), .junkUtility(let b)): return a == b
            case (.accidental, .accidental): return true
            case (.smudged(let a), .smudged(let b)): return a == b
            default: return false
            }
        }
    }

    enum BlurrySeverity: String, Equatable {
        case veryBlurry = "Very Blurry"
        case slightlySoft = "Slightly Soft"
    }

    struct QualityIssue: Identifiable, Equatable {
        let id: String           // asset.localIdentifier
        let asset: PHAsset
        let issue: IssueType
        let score: Float         // 0.0 (worst) to 1.0 (best)

        static func == (lhs: QualityIssue, rhs: QualityIssue) -> Bool {
            lhs.id == rhs.id && lhs.issue == rhs.issue
        }
    }

    // MARK: - Constants

    /// Laplacian variance thresholds for blur detection.
    /// These were calibrated against common photo quality — lower variance = blurrier.
    nonisolated static let veryBlurryThreshold: Float = 300
    nonisolated static let slightlySoftThreshold: Float = 700

    /// Eye aspect ratio threshold for closed-eye detection.
    /// Below this ratio, eyes are considered closed.
    private nonisolated static let eyeClosedEARThreshold: Float = 0.2

    private let ignoredStore = IgnoredAssetsStore.shared

    // MARK: - Single-Pass Scan (all issue types)

    /// Scans photos for all issue types in one pass per asset.
    /// - Parameters:
    ///   - limit: Number of photos to scan. Pass nil to scan all (battery-intensive).
    ///   - onItemFound: Called whenever any quality issue is detected.
    ///   - progressHandler: Called on each processed photo with (current, total).
    func scanAll(
        limit: Int?,
        onItemFound: @escaping @Sendable (QualityIssue) -> Void,
        progressHandler: @escaping @Sendable (Int, Int) -> Void
    ) async {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let allPhotos = PHAsset.fetchAssets(with: fetchOptions)
        let limitToScan = limit ?? allPhotos.count

        var assets: [PHAsset] = []
        for i in 0..<allPhotos.count {
            let asset = allPhotos.object(at: i)
            let id = asset.localIdentifier
            let isIgnored = ignoredStore.isGroupIgnored([id], context: .blurryPhotos)
                || ignoredStore.isGroupIgnored([id], context: .eyesClosed)
                || ignoredStore.isGroupIgnored([id], context: .messagingJunk)
                || ignoredStore.isGroupIgnored([id], context: .accidentalPhotos)
                || ignoredStore.isGroupIgnored([id], context: .smudgedPhotos)
            if !isIgnored { assets.append(asset) }
            if assets.count >= limitToScan { break }
        }
        guard !assets.isEmpty else { return }

        let maxConcurrent = 4
        var processedCount = 0

        await withTaskGroup(of: QualityIssue?.self) { group in
            for asset in assets.prefix(maxConcurrent) {
                let a = asset
                group.addTask { await self.analyzeAll(asset: a) }
            }
            var index = maxConcurrent
            for await result in group {
                if let issue = result { onItemFound(issue) }
                processedCount += 1
                progressHandler(processedCount, limitToScan)
                if index < assets.count {
                    let next = assets[index]
                    group.addTask { await self.analyzeAll(asset: next) }
                    index += 1
                }
            }
        }
    }

    // MARK: - Blur Detection (legacy — kept for compatibility)

    /// Scans the most recent photos for blur using Laplacian variance.
    /// - Parameters:
    ///   - limit: Number of photos to scan. Pass nil to scan all (battery-intensive).
    ///   - onItemFound: Called whenever a blurry issue is detected.
    ///   - progressHandler: Called on each processed photo with (current, total).
    func scanForBlurry(
        limit: Int?,
        onItemFound: @escaping @Sendable (QualityIssue) -> Void,
        progressHandler: @escaping @Sendable (Int, Int) -> Void
    ) async {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let allPhotos = PHAsset.fetchAssets(with: fetchOptions)
        let limitToScan = limit ?? allPhotos.count

        var assets: [PHAsset] = []
        for i in 0..<allPhotos.count {
            let asset = allPhotos.object(at: i)
            if !ignoredStore.isGroupIgnored([asset.localIdentifier], context: .blurryPhotos) {
                assets.append(asset)
            }
            if assets.count >= limitToScan { break }
        }

        guard !assets.isEmpty else { return }

        let maxConcurrent = 4
        var processedCount = 0

        await withTaskGroup(of: QualityIssue?.self) { group in
            for asset in assets.prefix(maxConcurrent) {
                group.addTask { await self.analyzeBlur(asset: asset) }
            }

            var index = maxConcurrent
            for await result in group {
                if let issue = result {
                    onItemFound(issue)
                }

                processedCount += 1
                progressHandler(processedCount, limitToScan)

                if index < assets.count {
                    let nextAsset = assets[index]
                    group.addTask { await self.analyzeBlur(asset: nextAsset) }
                    index += 1
                }
            }
        }
    }

    // MARK: - Eyes-Closed Detection (legacy — kept for compatibility)

    /// Scans the most recent photos for faces with closed eyes.
    /// - Parameters:
    ///   - limit: Number of photos to scan. Pass nil to scan all (battery-intensive).
    ///   - onItemFound: Called whenever an eyesClosed issue is detected.
    ///   - progressHandler: Called on each processed photo with (current, total).
    func scanForEyesClosed(
        limit: Int?,
        onItemFound: @escaping @Sendable (QualityIssue) -> Void,
        progressHandler: @escaping @Sendable (Int, Int) -> Void
    ) async {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let allPhotos = PHAsset.fetchAssets(with: fetchOptions)
        let limitToScan = limit ?? allPhotos.count

        var assets: [PHAsset] = []
        for i in 0..<allPhotos.count {
            let asset = allPhotos.object(at: i)
            if !ignoredStore.isGroupIgnored([asset.localIdentifier], context: .eyesClosed) {
                assets.append(asset)
            }
            if assets.count >= limitToScan { break }
        }

        guard !assets.isEmpty else { return }

        let maxConcurrent = 4
        var processedCount = 0

        await withTaskGroup(of: QualityIssue?.self) { group in
            for asset in assets.prefix(maxConcurrent) {
                group.addTask { await self.analyzeEyesClosed(asset: asset) }
            }

            var index = maxConcurrent
            for await result in group {
                if let issue = result {
                    onItemFound(issue)
                }

                processedCount += 1
                progressHandler(processedCount, limitToScan)

                if index < assets.count {
                    let nextAsset = assets[index]
                    group.addTask { await self.analyzeEyesClosed(asset: nextAsset) }
                    index += 1
                }
            }
        }
    }

    // MARK: - Ignore Helpers (Blurry / Eyes Closed)

    func ignoreBlurry(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .blurryPhotos)
    }

    func ignoreEyesClosed(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .eyesClosed)
    }

    var ignoredBlurryCount: Int {
        ignoredStore.ignoredCount(for: .blurryPhotos)
    }

    var ignoredEyesClosedCount: Int {
        ignoredStore.ignoredCount(for: .eyesClosed)
    }

    func clearIgnoredBlurry() {
        ignoredStore.clearAll(for: .blurryPhotos)
    }

    func clearIgnoredEyesClosed() {
        ignoredStore.clearAll(for: .eyesClosed)
    }

    // MARK: - Ignore Helpers (new categories)

    func ignoreJunkUtility(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .messagingJunk)
    }

    func ignoreAccidental(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .accidentalPhotos)
    }

    func ignoreSmudged(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .smudgedPhotos)
    }

    var ignoredJunkCount: Int {
        ignoredStore.ignoredCount(for: .messagingJunk)
    }

    var ignoredAccidentalCount: Int {
        ignoredStore.ignoredCount(for: .accidentalPhotos)
    }

    var ignoredSmudgedCount: Int {
        ignoredStore.ignoredCount(for: .smudgedPhotos)
    }

    func clearIgnoredJunk() {
        ignoredStore.clearAll(for: .messagingJunk)
    }

    func clearIgnoredAccidental() {
        ignoredStore.clearAll(for: .accidentalPhotos)
    }

    func clearIgnoredSmudged() {
        ignoredStore.clearAll(for: .smudgedPhotos)
    }

    // MARK: - Private: Single-Pass Analysis

    /// Analyzes a single photo for all issue types in one Vision pass.
    private nonisolated func analyzeAll(asset: PHAsset) async -> QualityIssue? {
        guard let image = await AssetImageLoader.thumbnail(
            for: asset, targetSize: CGSize(width: 512, height: 512), allowNetwork: false
        ), let cgImage = image.cgImage else { return nil }

        // --- Blur (Laplacian, shared static method — CPU only, no Vision) ---
        let blurResult = await Task.detached(priority: .userInitiated) {
            QualityEngine.computeBlurVariance(cgImage: cgImage)
        }.value

        // --- Eyes closed (old synchronous Vision handler — VNDetectFaceLandmarksRequest
        //     does not yet have a new-style async API in this SDK) ---
        // Return only plain Int values — VNFaceObservation is not Sendable in Swift 6.
        let (faceCount, closedEyeCount): (Int, Int) = await Task.detached(priority: .userInitiated) {
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let landmarksReq = VNDetectFaceLandmarksRequest()
            try? handler.perform([landmarksReq])
            let faces = landmarksReq.results ?? []
            var closed = 0
            for face in faces {
                guard let landmarks = face.landmarks else { continue }
                if QualityEngine.isEyeClosedStatic(landmarks.leftEye, threshold: 0.2)
                    || QualityEngine.isEyeClosedStatic(landmarks.rightEye, threshold: 0.2) {
                    closed += 1
                }
            }
            return (faces.count, closed)
        }.value

        // --- Aesthetics / utility (new async Vision API, consistent with BestShotScorer) ---
        var isUtility = false
        let aestheticsReq = CalculateImageAestheticsScoresRequest()
        if let obs = try? await aestheticsReq.perform(on: cgImage) {
            isUtility = obs.isUtility
        }

        // --- Classification for label-based junk (old handler style — no async API yet) ---
        let classificationLabels: [String] = await Task.detached(priority: .userInitiated) {
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let classifyReq = VNClassifyImageRequest()
            guard (try? handler.perform([classifyReq])) != nil else { return [] }
            return (classifyReq.results ?? [])
                .prefix(5)
                .map { "\($0.identifier):\(String(format: "%.2f", $0.confidence))" }
        }.value

        // --- Saliency for accidental shot detection ---
        let hasSaliency: Bool = await Task.detached(priority: .userInitiated) {
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
            guard (try? handler.perform([saliencyReq])) != nil,
                  let obs = saliencyReq.results?.first as? VNSaliencyImageObservation else {
                return true  // Assume salient if request fails
            }
            return !(obs.salientObjects?.isEmpty ?? true)
        }.value

        // --- Lens smudge (iOS 26+) ---
        // TODO: VNDetectLensSmudgeRequest not yet available in SDK — skipping smudge detection
        let smudgeConfidence: Float = 0

        // --- Determine issue type by priority ---

        // 1. Smudge (high confidence needed)
        if smudgeConfidence >= 0.8 {
            return QualityIssue(
                id: asset.localIdentifier, asset: asset,
                issue: .smudged(confidence: smudgeConfidence),
                score: 1.0 - smudgeConfidence
            )
        }

        // 2. Blur
        if let variance = blurResult {
            if variance < QualityEngine.veryBlurryThreshold {
                return QualityIssue(
                    id: asset.localIdentifier, asset: asset,
                    issue: .blurry(severity: .veryBlurry),
                    score: variance / QualityEngine.slightlySoftThreshold
                )
            } else if variance < QualityEngine.slightlySoftThreshold {
                return QualityIssue(
                    id: asset.localIdentifier, asset: asset,
                    issue: .blurry(severity: .slightlySoft),
                    score: variance / QualityEngine.slightlySoftThreshold
                )
            }
        }

        // 3. Eyes closed
        if closedEyeCount > 0 {
            return QualityIssue(
                id: asset.localIdentifier, asset: asset,
                issue: .eyesClosed(faceCount: closedEyeCount),
                score: Float(faceCount - closedEyeCount) / Float(max(faceCount, 1))
            )
        }

        // 4. Junk / utility
        // Exclude screenshots — those belong to Screenshot Purge feature
        let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        if !isScreenshot && isUtility {
            return QualityIssue(
                id: asset.localIdentifier, asset: asset,
                issue: .junkUtility(labels: classificationLabels),
                score: 0.2
            )
        }

        // 5. Accidental (no salient objects, not a screenshot)
        if !hasSaliency && !isScreenshot {
            return QualityIssue(
                id: asset.localIdentifier, asset: asset,
                issue: .accidental,
                score: 0.1
            )
        }

        return nil  // photo looks fine
    }

    // MARK: - Private: Blur Analysis (legacy path — uses cache)

    /// Analyzes a single photo for blur using Laplacian variance.
    /// The Laplacian operator highlights edges — a sharp photo has high variance, a blurry one has low.
    private nonisolated func analyzeBlur(asset: PHAsset) async -> QualityIssue? {
        // Cache-first: return cached blur variance if fresh
        let cache = AnalysisCacheStore.shared
        if let cached = await cache.cachedAnalysis(for: asset.localIdentifier, modificationDate: asset.modificationDate),
           let variance = cached.blurVariance {
            return QualityEngine.classifyBlur(asset: asset, variance: variance)
        }

        guard let image = await AssetImageLoader.thumbnail(
            for: asset,
            targetSize: CGSize(width: 256, height: 256),
            allowNetwork: false
        ) else {
            return nil
        }
        guard let cgImage = image.cgImage else { return nil }

        let variance: Float? = await Task.detached(priority: .userInitiated) {
            QualityEngine.computeBlurVariance(cgImage: cgImage)
        }.value

        guard let variance else { return nil }

        // Write through to cache
        let analysis = CachedAnalysis(modificationDate: asset.modificationDate, blurVariance: variance)
        await cache.upsert(analysis, key: asset.localIdentifier)

        return QualityEngine.classifyBlur(asset: asset, variance: variance)
    }

    /// Computes Laplacian variance for blur detection.
    /// Static and nonisolated so it can be called from Task.detached without capturing self.
    /// Creates a local CIContext — CIContext is thread-safe per Apple docs.
    private nonisolated static func computeBlurVariance(cgImage: CGImage) -> Float? {
        let ciImage = CIImage(cgImage: cgImage)

        // Convert to grayscale
        guard let grayscale = CIFilter(name: "CIPhotoEffectMono", parameters: [kCIInputImageKey: ciImage])?.outputImage else {
            return nil
        }

        // Apply Laplacian kernel for edge detection
        // Kernel: [0, 1, 0, 1, -4, 1, 0, 1, 0]
        let weights: [CGFloat] = [0, 1, 0, 1, -4, 1, 0, 1, 0]
        guard let laplacian = CIFilter(
            name: "CIConvolution3X3",
            parameters: [
                kCIInputImageKey: grayscale,
                "inputWeights": CIVector(values: weights, count: 9),
                "inputBias": 0.5  // Shift to avoid negative values
            ]
        )?.outputImage else {
            return nil
        }

        let extent = grayscale.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        // Sample center region (avoid edges which can have artifacts)
        let sampleRect = extent.insetBy(dx: extent.width * 0.1, dy: extent.height * 0.1)
        guard sampleRect.width > 0, sampleRect.height > 0 else { return nil }

        let pixelCount = Int(sampleRect.width) * Int(sampleRect.height)
        var pixelData = [UInt8](repeating: 0, count: pixelCount * 4)
        let localContext = CIContext()
        localContext.render(
            laplacian,
            toBitmap: &pixelData,
            rowBytes: Int(sampleRect.width) * 4,
            bounds: sampleRect,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        // Calculate variance of the red channel (grayscale, so R=G=B)
        var sum: Float = 0
        var sumSquared: Float = 0
        let count = Float(pixelCount)

        for i in stride(from: 0, to: pixelData.count, by: 4) {
            let value = Float(pixelData[i])
            sum += value
            sumSquared += value * value
        }

        let mean = sum / count
        return (sumSquared / count) - (mean * mean)
    }

    /// Classifies a precomputed Laplacian variance into a QualityIssue.
    private nonisolated static func classifyBlur(asset: PHAsset, variance: Float) -> QualityIssue? {
        if variance < veryBlurryThreshold {
            return QualityIssue(
                id: asset.localIdentifier,
                asset: asset,
                issue: .blurry(severity: .veryBlurry),
                score: variance / slightlySoftThreshold
            )
        } else if variance < slightlySoftThreshold {
            return QualityIssue(
                id: asset.localIdentifier,
                asset: asset,
                issue: .blurry(severity: .slightlySoft),
                score: variance / slightlySoftThreshold
            )
        } else {
            return nil  // Sharp enough — don't flag
        }
    }

    // MARK: - Private: Eyes-Closed Analysis (legacy path)

    /// Analyzes a single photo for faces with closed eyes using Vision face landmarks.
    private nonisolated func analyzeEyesClosed(asset: PHAsset) async -> QualityIssue? {
        // Use 512x512 — faces need more resolution than blur detection
        guard let image = await AssetImageLoader.thumbnail(
            for: asset,
            targetSize: CGSize(width: 512, height: 512),
            allowNetwork: false
        ) else {
            return nil
        }
        guard let cgImage = image.cgImage else { return nil }

        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        return await Task.detached(priority: .userInitiated) {
            do {
                try handler.perform([request])
            } catch {
                return nil
            }

            guard let results = request.results, !results.isEmpty else {
                return nil  // No faces detected
            }

            var closedEyeCount = 0

            for face in results {
                guard let landmarks = face.landmarks else { continue }

                let leftEyeClosed = QualityEngine.isEyeClosedStatic(landmarks.leftEye, threshold: QualityEngine.eyeClosedEARThreshold)
                let rightEyeClosed = QualityEngine.isEyeClosedStatic(landmarks.rightEye, threshold: QualityEngine.eyeClosedEARThreshold)

                if leftEyeClosed || rightEyeClosed {
                    closedEyeCount += 1
                }
            }

            guard closedEyeCount > 0 else { return nil }
            return QualityIssue(
                id: asset.localIdentifier,
                asset: asset,
                issue: .eyesClosed(faceCount: closedEyeCount),
                score: Float(results.count - closedEyeCount) / Float(results.count)
            )
        }.value
    }

    /// Determines if an eye is closed by calculating the Eye Aspect Ratio (EAR).
    /// Static so it can be called from Task.detached without capturing self.
    private nonisolated static func isEyeClosedStatic(_ eye: VNFaceLandmarkRegion2D?, threshold: Float) -> Bool {
        guard let eye = eye else { return false }
        let points = eye.normalizedPoints

        // Need at least 6 points for EAR calculation (standard eye landmark layout)
        guard points.count >= 6 else { return false }

        // Eye Aspect Ratio (EAR):
        // EAR = (|p2-p6| + |p3-p5|) / (2 * |p1-p4|)
        let vertical1 = pointDistance(points[1], points[5])
        let vertical2 = pointDistance(points[2], points[4])
        let horizontal = pointDistance(points[0], points[3])

        guard horizontal > 0 else { return false }

        let ear = (vertical1 + vertical2) / (2.0 * horizontal)
        return Float(ear) < threshold
    }

    private nonisolated static func pointDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        sqrt(pow(a.x - b.x, 2) + pow(a.y - b.y, 2))
    }
}
