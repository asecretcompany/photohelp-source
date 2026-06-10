import Foundation
import Vision
import Photos

enum BestShotScorer {

    // MARK: - Pure Scoring (testable, no Photos)

    /// Combines aesthetics, face capture quality, and blur into a single 0–1 score.
    /// Higher = better shot.
    static func score(
        aesthetics: Float?,
        faceQuality: Float?,
        blurVariance: Float?
    ) -> Float {
        guard aesthetics != nil || faceQuality != nil || blurVariance != nil else { return 0 }
        // If faces are present, face capture quality dominates
        if let fq = faceQuality, fq >= 0 {
            let aestheticsContrib = aesthetics.map { $0 * 0.4 } ?? 0
            return fq * 0.6 + aestheticsContrib
        }
        // No faces: aesthetics + blur as tiebreak
        let a = aesthetics ?? 0.5
        let b = blurVariance.map { min($0 / 1000.0, 1.0) } ?? 0.5  // normalize blur
        return a * 0.7 + b * 0.3
    }

    // MARK: - Async Batch Scoring

    /// Scores a group of assets using Vision aesthetics + face capture quality.
    /// Cache-first. Returns `(asset, score)` sorted descending (best first).
    static func scoredAssets(
        _ assets: [PHAsset]
    ) async -> [(asset: PHAsset, score: Float)] {
        let cache = AnalysisCacheStore.shared
        var results: [(PHAsset, Float)] = []

        for asset in assets {
            // Try cache first
            if let cached = await cache.cachedAnalysis(
                for: asset.localIdentifier,
                modificationDate: asset.modificationDate
            ) {
                let s = score(
                    aesthetics: cached.aestheticsScore,
                    faceQuality: cached.faceCaptureQuality,
                    blurVariance: cached.blurVariance
                )
                results.append((asset, s))
                continue
            }

            // Live compute: load 512px thumbnail
            guard let image = await AssetImageLoader.thumbnail(
                for: asset, targetSize: CGSize(width: 512, height: 512), allowNetwork: false
            ), let cgImage = image.cgImage else {
                results.append((asset, 0))
                continue
            }

            // Run Vision requests using async Swift Vision API
            let (aesthetics, isUtility, faceQuality) = await Task.detached(priority: .userInitiated) {
                var aestheticsScore: Float? = nil
                var isUtilityFlag: Bool? = nil
                var faceCaptureQuality: Float? = nil

                // Aesthetics
                let aestheticsReq = CalculateImageAestheticsScoresRequest()
                if let obs = try? await aestheticsReq.perform(on: cgImage) {
                    aestheticsScore = obs.overallScore
                    isUtilityFlag = obs.isUtility
                }

                // Face capture quality
                let faceReq = DetectFaceCaptureQualityRequest()
                if let faces = try? await faceReq.perform(on: cgImage), !faces.isEmpty {
                    faceCaptureQuality = faces.compactMap { $0.captureQuality?.score }.max()
                }

                return (aestheticsScore, isUtilityFlag, faceCaptureQuality)
            }.value

            // Write through to cache
            let cachedValue = CachedAnalysis(
                modificationDate: asset.modificationDate,
                featurePrint: nil,
                featurePrintCount: nil,
                blurVariance: nil,
                aestheticsScore: aesthetics,
                isUtility: isUtility,
                faceCaptureQuality: faceQuality
            )
            await cache.upsert(cachedValue, key: asset.localIdentifier)

            let s = score(aesthetics: aesthetics, faceQuality: faceQuality, blurVariance: nil)
            results.append((asset, s))
        }

        return results.sorted { $0.1 > $1.1 }
    }
}
