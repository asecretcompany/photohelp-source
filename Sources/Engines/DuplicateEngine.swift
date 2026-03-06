import Foundation
import Photos
import CryptoKit
import Vision
import UIKit

@MainActor
class DuplicateEngine: ObservableObject {
    @Published var isScanning = false
    @Published var exactDuplicates: [[PHAsset]] = []
    @Published var nearMatches: [[PHAsset]] = []
    
    /// Dedicated actor for thread-safe Vision feature print operations
    private let similarityEngine = SimilarityEngine()
    private let ignoredStore = IgnoredAssetsStore.shared
    
    // MARK: - Exact Matches
    
    func scanForExactDuplicates() async {
        isScanning = true
        exactDuplicates.removeAll()
        
        // Step 1: Fetch all photos
        var allAssets: [PHAsset] = []
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        
        let fetchResult = PHAsset.fetchAssets(with: fetchOptions)
        fetchResult.enumerateObjects { (asset, _, _) in
            allAssets.append(asset)
        }
        
        // Step 2: "The Fast Pass" — bucket by metadata hashes:
        // creationDate (truncated to the second) + pixelWidth + pixelHeight
        // This is O(N), runs in milliseconds, and catches 95% of exact duplicates
        // without loading a single image.
        var fastPassGroups: [String: [PHAsset]] = [:]
        
        for asset in allAssets {
            guard let creationDate = asset.creationDate?.timeIntervalSince1970 else { continue }
            // Round to nearest second
            let roundedDate = Int(creationDate)
            let key = "\(roundedDate)_\(asset.pixelWidth)x\(asset.pixelHeight)"
            
            fastPassGroups[key, default: []].append(asset)
        }
        
        // Only keep groups with > 1 asset
        let potentialDuplicates = fastPassGroups.values.filter { $0.count > 1 }
        
        // Step 3: Strictly hash the raw data of potential duplicates to confirm exact match
        var confirmedDuplicates: [[PHAsset]] = []
        
        for group in potentialDuplicates {
            var hashes: [String: [PHAsset]] = [:]
            
            for asset in group {
                if let hash = await getSHA256Hash(for: asset) {
                    hashes[hash, default: []].append(asset)
                }
            }
            
            let verifiedGroup = hashes.values.filter { $0.count > 1 }
            confirmedDuplicates.append(contentsOf: verifiedGroup)
        }
        
        // Filter out ignored groups
        self.exactDuplicates = confirmedDuplicates.filter { group in
            let ids = group.map { $0.localIdentifier }
            return !ignoredStore.isGroupIgnored(ids, context: .exactDuplicates)
        }
        isScanning = false
        
        // Haptic feedback on scan completion
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }
    
    // Gets the SHA256 Hash of the raw asset data without decoding the image into memory
    private func getSHA256Hash(for asset: PHAsset) async -> String? {
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isSynchronous = false
            options.deliveryMode = .fastFormat
            options.isNetworkAccessAllowed = true // Required if Optimized Storage is on
            
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let error = info?[PHImageErrorKey] as? Error {
                    print("Error fetching data for hash: \(error)")
                    continuation.resume(returning: nil)
                    return
                }
                
                guard let data = data else {
                    continuation.resume(returning: nil)
                    return
                }
                
                let hash = SHA256.hash(data: data)
                let hashString = hash.compactMap { String(format: "%02x", $0) }.joined()
                continuation.resume(returning: hashString)
            }
        }
    }
    
    // MARK: - Near Matches (Vision via SimilarityEngine actor)
    
    func scanForNearMatches() async {
        isScanning = true
        nearMatches.removeAll()
        
        let allAssets = fetchAllImageAssets()
        var featurePrints: [(asset: PHAsset, print: VNFeaturePrintObservation)] = []
        
        // 1. Generate prints via the dedicated SimilarityEngine actor
        for asset in allAssets {
            do {
                let featurePrint = try await similarityEngine.generateFeaturePrint(for: asset)
                featurePrints.append((asset, featurePrint))
            } catch {
                print("Failed to generate feature print: \(error)")
            }
        }
        
        // 2. Compare distances via the SimilarityEngine actor
        var matches: [[PHAsset]] = []
        var processedAssets = Set<String>()
        
        for i in 0..<featurePrints.count {
            let baseItem = featurePrints[i]
            let baseId = baseItem.asset.localIdentifier
            
            if processedAssets.contains(baseId) { continue }
            
            var currentMatchGroup: [PHAsset] = [baseItem.asset]
            processedAssets.insert(baseId)
            
            for j in (i + 1)..<featurePrints.count {
                let compareItem = featurePrints[j]
                let compareId = compareItem.asset.localIdentifier
                
                if processedAssets.contains(compareId) { continue }
                
                do {
                    let isSimilar = try await similarityEngine.areVisuallySimilar(baseItem.print, compareItem.print)
                    if isSimilar {
                        currentMatchGroup.append(compareItem.asset)
                        processedAssets.insert(compareId)
                    }
                } catch {
                    print("Error computing distance: \(error)")
                }
            }
            
            if currentMatchGroup.count > 1 {
                matches.append(currentMatchGroup)
            }
        }
        
        // Filter out ignored groups
        self.nearMatches = matches.filter { group in
            let ids = group.map { $0.localIdentifier }
            return !ignoredStore.isGroupIgnored(ids, context: .nearMatches)
        }
        isScanning = false
        
        // Haptic feedback on scan completion
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }
    
    /// Removes a deleted asset from both duplicate lists immediately (no rescan needed)
    func removeDeletedAsset(_ asset: PHAsset) {
        let id = asset.localIdentifier
        
        // Remove from exact duplicates
        exactDuplicates = exactDuplicates.compactMap { group in
            let filtered = group.filter { $0.localIdentifier != id }
            return filtered.count > 1 ? filtered : nil  // drop groups that are no longer duplicates
        }
        
        // Remove from near matches
        nearMatches = nearMatches.compactMap { group in
            let filtered = group.filter { $0.localIdentifier != id }
            return filtered.count > 1 ? filtered : nil
        }
    }
    
    /// Ignores a group so it won't appear in future scans,
    /// and immediately removes it from the current results.
    func ignoreExactDuplicateGroup(at index: Int) {
        guard index < exactDuplicates.count else { return }
        let group = exactDuplicates[index]
        let ids = group.map { $0.localIdentifier }
        ignoredStore.ignoreGroup(ids, context: .exactDuplicates)
        exactDuplicates.remove(at: index)
    }
    
    func ignoreNearMatchGroup(at index: Int) {
        guard index < nearMatches.count else { return }
        let group = nearMatches[index]
        let ids = group.map { $0.localIdentifier }
        ignoredStore.ignoreGroup(ids, context: .nearMatches)
        nearMatches.remove(at: index)
    }
    
    /// Number of currently ignored groups per context.
    var ignoredExactCount: Int { ignoredStore.ignoredCount(for: .exactDuplicates) }
    var ignoredNearCount: Int { ignoredStore.ignoredCount(for: .nearMatches) }
    
    func clearIgnored(for context: IgnoredAssetsStore.Context) {
        ignoredStore.clearAll(for: context)
    }
    
    private func fetchAllImageAssets() -> [PHAsset] {
        var assets: [PHAsset] = []
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        result.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        return assets
    }
}
