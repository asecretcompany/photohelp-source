import SwiftUI
import PhotosUI
import Photos

/// A SwiftUI wrapper around Apple's native PHPickerViewController.
///
/// This picker runs out-of-process — the host app has zero visibility into the user's
/// photo library while the picker is active. No photo library permissions required for read-only access.
///
/// If the user has Google Photos installed and sharing enabled, their Google Photos cloud
/// media appears natively in this picker — no Google Sign-In or API calls needed.
struct NativePhotoPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPhotosSaved: (Int, Int) -> Void  // (successCount, failCount)
    
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.images, .videos])
        config.selectionLimit = 0  // Unlimited selection
        config.preferredAssetRepresentationMode = .current  // Avoid re-encoding
        
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: NativePhotoPicker
        
        init(parent: NativePhotoPicker) {
            self.parent = parent
        }
        
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.isPresented = false
            
            guard !results.isEmpty else {
                // User cancelled — no photos selected
                return
            }
            
            // Save selected items to Apple Photos library in the background
            Task { @MainActor in
                let (success, fail) = await self.saveResults(results)
                self.parent.onPhotosSaved(success, fail)
            }
        }
        
        /// Memory-efficient save: loads file representations to disk instead of full UIImage in RAM.
        /// This prevents OOM crashes when users select many high-res photos or 4K videos.
        private func saveResults(_ results: [PHPickerResult]) async -> (Int, Int) {
            var successCount = 0
            var failCount = 0
            
            for result in results {
                let provider = result.itemProvider
                
                // Try video first, then image
                let typeIdentifier: String
                if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    typeIdentifier = UTType.movie.identifier
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    typeIdentifier = UTType.image.identifier
                } else {
                    failCount += 1
                    continue
                }
                
                let saved = await saveItem(provider: provider, typeIdentifier: typeIdentifier)
                if saved {
                    successCount += 1
                } else {
                    failCount += 1
                }
            }
            
            return (successCount, failCount)
        }
        
        /// Loads the file representation to a temp file, then saves to the Photo Library.
        /// Using loadFileRepresentation is far more memory-efficient than loadObject<UIImage>
        /// because iOS writes to disk instead of decompressing into RAM.
        private func saveItem(provider: NSItemProvider, typeIdentifier: String) async -> Bool {
            return await withCheckedContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                    guard let url = url, error == nil else {
                        print("📷 Load file error: \(error?.localizedDescription ?? "unknown")")
                        continuation.resume(returning: false)
                        return
                    }
                    
                    // Copy to a temporary location (the provided URL is deleted after this block)
                    let tempURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(url.pathExtension)
                    
                    do {
                        try FileManager.default.copyItem(at: url, to: tempURL)
                    } catch {
                        print("📷 Copy error: \(error)")
                        continuation.resume(returning: false)
                        return
                    }
                    
                    // Save to Photo Library
                    PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        let resourceType: PHAssetResourceType = typeIdentifier == UTType.movie.identifier ? .video : .photo
                        request.addResource(with: resourceType, fileURL: tempURL, options: nil)
                    } completionHandler: { success, error in
                        // Clean up temp file
                        try? FileManager.default.removeItem(at: tempURL)
                        
                        if let error = error {
                            print("📷 Save to library error: \(error)")
                        }
                        continuation.resume(returning: success)
                    }
                }
            }
        }
    }
}
