import Photos
import Vision
import CoreImage
import UIKit

/// Thread-safe actor for detecting objectively "bad" photos: blurry shots and eyes-closed shots.
/// Uses Core Image Laplacian variance for blur detection and Vision face landmarks for eyes-closed.
/// All analysis happens 100% on-device — nothing leaves the phone.
actor QualityEngine {

    // MARK: - Types

    enum IssueType: Equatable {
        case blurry(severity: BlurrySeverity)
        case eyesClosed(faceCount: Int)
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
    private nonisolated static let veryBlurryThreshold: Float = 300
    private nonisolated static let slightlySoftThreshold: Float = 700

    /// Eye aspect ratio threshold for closed-eye detection.
    /// Below this ratio, eyes are considered closed.
    private nonisolated static let eyeClosedEARThreshold: Float = 0.2

    private let ignoredStore = IgnoredAssetsStore.shared
    private let ciContext = CIContext()

    // MARK: - Blur Detection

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
            // Swift 6: capture a per-iteration `let` element, not the mutable
            // `assets` array, inside the sending child-task closure.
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

    // MARK: - Eyes-Closed Detection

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
            // Swift 6: capture a per-iteration `let` element, not the mutable
            // `assets` array, inside the sending child-task closure.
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

    // MARK: - Ignore Helpers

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

    // MARK: - Private: Blur Analysis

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

        // Render to bitmap and calculate variance off the calling context
        let variance: Float? = await Task.detached(priority: .userInitiated) {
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
        }.value

        guard let variance else { return nil }

        // Write through to cache
        let analysis = CachedAnalysis(modificationDate: asset.modificationDate, blurVariance: variance)
        await cache.upsert(analysis, key: asset.localIdentifier)

        return QualityEngine.classifyBlur(asset: asset, variance: variance)
    }

    /// Classifies a precomputed Laplacian variance into a QualityIssue.
    /// Extracted as a static method so it is callable from both the cache-hit
    /// and computation paths without a DispatchQueue continuation.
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

    // MARK: - Private: Eyes-Closed Analysis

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

        // Offload synchronous Vision perform off the calling context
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
    /// EAR measures the ratio of vertical eye opening to horizontal eye width.
    /// Static so it can be called from Task.detached without capturing self.
    private nonisolated static func isEyeClosedStatic(_ eye: VNFaceLandmarkRegion2D?, threshold: Float) -> Bool {
        guard let eye = eye else { return false }
        let points = eye.normalizedPoints

        // Need at least 6 points for EAR calculation (standard eye landmark layout)
        guard points.count >= 6 else { return false }

        // Eye Aspect Ratio (EAR):
        // EAR = (|p2-p6| + |p3-p5|) / (2 * |p1-p4|)
        // Where p1-p6 are the eye landmark points going clockwise from the outer corner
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
