import ImageIO
import Photos

/// Utility for metadata-preserving HEIF re-encoding and album membership management.
enum ImageReencoder {

    /// Re-encodes image data as HEIF, copying all source metadata (EXIF, GPS, TIFF, etc.)
    /// Uses CGImageSource/CGImageDestination instead of CIContext so metadata is preserved.
    static func heifData(from sourceData: Data, quality: CGFloat = 0.85) -> Data? {
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil) else { return nil }

        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(output as CFMutableData, "public.heic" as CFString, 1, nil) else { return nil }

        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        // Copy metadata separately — kCGImageDestinationMergeMetadata only works with CopyImageSource,
        // not AddImageFromSource. CGImageDestinationAddImageAndMetadata is the cross-format path.
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)  // nil if source has no metadata

        let imageOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImageAndMetadata(dest, cgImage, metadata, imageOptions as CFDictionary)

        guard CGImageDestinationFinalize(dest) else { return nil }
        return output as Data
    }

    /// Returns all user albums (`.album` type) that contain the given asset.
    static func albums(containing asset: PHAsset) -> [PHAssetCollection] {
        var collections: [PHAssetCollection] = []
        let result = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        result.enumerateObjects { collection, _, _ in
            collections.append(collection)
        }
        return collections
    }

    /// Adds `newAsset` to every user album that `original` belongs to.
    /// Safe to call with an asset that belongs to no albums — returns immediately.
    static func add(_ newAsset: PHAsset, toAlbumsOf original: PHAsset) async {
        let targetCollections = albums(containing: original)
        guard !targetCollections.isEmpty else { return }

        try? await PHPhotoLibrary.shared().performChanges {
            for collection in targetCollections {
                guard let changeRequest = PHAssetCollectionChangeRequest(for: collection) else { continue }
                changeRequest.addAssets([newAsset] as NSFastEnumeration)
            }
        }
    }
}
