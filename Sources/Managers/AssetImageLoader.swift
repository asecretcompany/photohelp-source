import Photos
import UIKit

/// Shared utility for loading images from PHAsset with correct continuation semantics.
///
/// Both methods use a `resumed` guard so the continuation is resumed exactly once —
/// critical because `PHImageManager` may fire its result handler more than once
/// (degraded placeholder + final delivery) when `isSynchronous = false`.
///
/// iCloud hang fix: when `allowNetwork = false` and the asset is iCloud-optimised,
/// iOS will only ever deliver a degraded frame (the full-res copy lives in iCloud and
/// we explicitly told it not to fetch it). In that case the caller would wait forever
/// for a non-degraded delivery that will never arrive. We detect this by checking
/// `PHImageResultIsInCloudKey` and accept the degraded image as a usable fallback.
enum AssetImageLoader {

    /// Requests a thumbnail for `asset` at `targetSize`.
    ///
    /// - Parameters:
    ///   - asset: The photo/video asset to load.
    ///   - targetSize: Pixel dimensions of the requested thumbnail.
    ///   - allowNetwork: When `false` (default), iCloud downloads are suppressed.
    ///     The iCloud degraded-frame fallback ensures the function never hangs.
    /// - Returns: A `UIImage` on success, `nil` on error or cancellation.
    static func thumbnail(
        for asset: PHAsset,
        targetSize: CGSize,
        allowNetwork: Bool = false
    ) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false
        options.resizeMode = .fast

        return await withCheckedContinuation { continuation in
            var resumed = false

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                guard !resumed else { return }

                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false

                // Error path — resume with nil regardless of degraded state
                if info?[PHImageErrorKey] != nil {
                    resumed = true
                    continuation.resume(returning: nil)
                    return
                }

                // Cancelled — resume with nil
                if let cancelled = info?[PHImageCancelledKey] as? Bool, cancelled {
                    resumed = true
                    continuation.resume(returning: nil)
                    return
                }

                if isDegraded {
                    // iCloud-optimised asset: iOS will only deliver degraded frames when
                    // network access is disallowed. Accept this as the best we can get
                    // rather than hanging the continuation forever.
                    let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                    if isInCloud && !allowNetwork {
                        resumed = true
                        continuation.resume(returning: image)
                    }
                    // Residual risk (allowNetwork: true): if iOS sends a degraded callback
                    // followed by an implicit cancellation that does NOT set
                    // PHImageCancelledKey, the continuation will never be resumed and the
                    // caller will hang. This is an OS-level edge case with no clean fix
                    // short of a timeout wrapper — callers on the network path should be
                    // aware of this possibility.
                    // Otherwise skip — wait for the non-degraded final delivery
                    return
                }

                // Non-degraded final delivery
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }

    /// Requests raw image data for `asset`.
    ///
    /// - Parameters:
    ///   - asset: The photo asset to load.
    ///   - allowNetwork: When `true` (default), iCloud downloads are permitted.
    /// - Returns: Raw image `Data` on success, `nil` on error or cancellation.
    static func imageData(
        for asset: PHAsset,
        allowNetwork: Bool = true
    ) async -> Data? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false

        return await withCheckedContinuation { continuation in
            var resumed = false

            PHImageManager.default().requestImageDataAndOrientation(
                for: asset,
                options: options
            ) { data, _, _, info in
                guard !resumed else { return }

                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false

                // Error path
                if info?[PHImageErrorKey] != nil {
                    resumed = true
                    continuation.resume(returning: nil)
                    return
                }

                // Cancelled
                if let cancelled = info?[PHImageCancelledKey] as? Bool, cancelled {
                    resumed = true
                    continuation.resume(returning: nil)
                    return
                }

                if isDegraded {
                    // iCloud-optimised: accept degraded data rather than hanging forever
                    let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                    if isInCloud && !allowNetwork {
                        resumed = true
                        continuation.resume(returning: data)
                    }
                    return
                }

                // Non-degraded final delivery
                resumed = true
                continuation.resume(returning: data)
            }
        }
    }
}
