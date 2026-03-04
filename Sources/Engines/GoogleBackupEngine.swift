import Foundation
import Photos
import GoogleSignIn
import UIKit

/// Handles bidirectional photo transfers between Apple Photos and Google Photos.
/// Google Photos API strictly prohibits deletion — transfers are always copies.
@MainActor
class GoogleBackupEngine: ObservableObject {
    
    enum BackupState: Equatable {
        case idle
        case uploading(current: Int, total: Int)
        case downloading(current: Int, total: Int)
        case completed(successCount: Int, failCount: Int)
        case error(String)
        
        static func == (lhs: BackupState, rhs: BackupState) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle): return true
            case (.uploading(let a, let b), .uploading(let c, let d)): return a == c && b == d
            case (.downloading(let a, let b), .downloading(let c, let d)): return a == c && b == d
            case (.completed(let a, let b), .completed(let c, let d)): return a == c && b == d
            case (.error(let a), .error(let b)): return a == b
            default: return false
            }
        }
    }
    
    /// Represents a media item from Google Photos
    struct GoogleMediaItem: Identifiable {
        let id: String
        let filename: String
        let mimeType: String
        let baseUrl: String
        var thumbnailUrl: String { baseUrl + "=w256-h256" }
        var downloadUrl: String { baseUrl + "=d" }
    }
    
    @Published var state: BackupState = .idle
    @Published var googlePhotos: [GoogleMediaItem] = []
    
    // Required Google Photos scopes
    static let photosReadOnlyScope = "https://www.googleapis.com/auth/photoslibrary.readonly"
    static let photosAppendScope = "https://www.googleapis.com/auth/photoslibrary.appendonly"
    
    // MARK: - Apple → Google (Upload)
    
    /// Upload selected PHAssets to Google Photos via the REST API.
    func uploadToGoogle(assets: [PHAsset]) async {
        guard let user = GIDSignIn.sharedInstance.currentUser else {
            state = .error("Not signed in to Google. Please sign in first.")
            return
        }
        
        let total = assets.count
        var successCount = 0
        var failCount = 0
        
        for (index, asset) in assets.enumerated() {
            state = .uploading(current: index + 1, total: total)
            
            guard let imageData = await fetchImageData(for: asset) else {
                failCount += 1
                continue
            }
            
            let accessToken: String
            do {
                let tokenResult = try await user.refreshTokensIfNeeded()
                accessToken = tokenResult.accessToken.tokenString
            } catch {
                failCount += 1
                print("Token refresh failed: \(error)")
                continue
            }
            
            guard let uploadToken = await uploadBytes(imageData, accessToken: accessToken) else {
                failCount += 1
                continue
            }
            
            let created = await createMediaItem(uploadToken: uploadToken, accessToken: accessToken, filename: asset.localIdentifier)
            if created {
                successCount += 1
            } else {
                failCount += 1
            }
        }
        
        state = .completed(successCount: successCount, failCount: failCount)
        
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }
    
    // MARK: - Google → Apple (Download)
    
    /// Lists the user's recent Google Photos (up to 50)
    func listGooglePhotos() async {
        guard let user = GIDSignIn.sharedInstance.currentUser else {
            state = .error("Not signed in to Google. Please sign in first.")
            return
        }
        
        let accessToken: String
        do {
            let tokenResult = try await user.refreshTokensIfNeeded()
            accessToken = tokenResult.accessToken.tokenString
        } catch {
            state = .error("Could not refresh Google credentials.")
            return
        }
        
        guard let url = URL(string: "https://photoslibrary.googleapis.com/v1/mediaItems?pageSize=50") else { return }
        
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                state = .error("Failed to load Google Photos (status \((response as? HTTPURLResponse)?.statusCode ?? -1))")
                return
            }
            
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = json["mediaItems"] as? [[String: Any]] {
                googlePhotos = items.compactMap { item in
                    guard let id = item["id"] as? String,
                          let filename = item["filename"] as? String,
                          let mimeType = item["mimeType"] as? String,
                          let baseUrl = item["baseUrl"] as? String else { return nil }
                    return GoogleMediaItem(id: id, filename: filename, mimeType: mimeType, baseUrl: baseUrl)
                }
            }
        } catch {
            state = .error("Network error: \(error.localizedDescription)")
        }
    }
    
    /// Downloads selected Google Photos and saves them to the local Apple photo library
    func downloadToApple(mediaItems: [GoogleMediaItem]) async {
        guard GIDSignIn.sharedInstance.currentUser != nil else {
            state = .error("Not signed in to Google.")
            return
        }
        
        let total = mediaItems.count
        var successCount = 0
        var failCount = 0
        
        for (index, item) in mediaItems.enumerated() {
            state = .downloading(current: index + 1, total: total)
            
            guard let url = URL(string: item.downloadUrl) else {
                failCount += 1
                continue
            }
            
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                    failCount += 1
                    continue
                }
                
                let saved = await saveToPhotoLibrary(imageData: data)
                if saved {
                    successCount += 1
                } else {
                    failCount += 1
                }
            } catch {
                print("Download error for \(item.filename): \(error)")
                failCount += 1
            }
        }
        
        state = .completed(successCount: successCount, failCount: failCount)
        
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }
    
    /// Saves downloaded image data to the local Apple Photos library
    private func saveToPhotoLibrary(imageData: Data) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: imageData, options: nil)
            }
            return true
        } catch {
            print("Failed to save to photo library: \(error)")
            return false
        }
    }
    
    // MARK: - Upload Helpers
    
    private func fetchImageData(for asset: PHAsset) async -> Data? {
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isSynchronous = false
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let error = info?[PHImageErrorKey] as? Error {
                    print("Error fetching image data: \(error)")
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }
    
    private func uploadBytes(_ data: Data, accessToken: String) async -> String? {
        guard let url = URL(string: "https://photoslibrary.googleapis.com/v1/uploads") else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("raw", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.timeoutInterval = 60
        request.httpBody = data
        
        do {
            let (responseData, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                print("Upload failed with status: \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                return nil
            }
            return String(data: responseData, encoding: .utf8)
        } catch {
            print("Upload network error: \(error)")
            return nil
        }
    }
    
    private func createMediaItem(uploadToken: String, accessToken: String, filename: String) async -> Bool {
        guard let url = URL(string: "https://photoslibrary.googleapis.com/v1/mediaItems:batchCreate") else { return false }
        
        let body: [String: Any] = [
            "newMediaItems": [
                [
                    "description": "Uploaded by PhotoHelp",
                    "simpleMediaItem": [
                        "uploadToken": uploadToken,
                        "fileName": "PhotoHelp_\(filename.prefix(20)).jpg"
                    ]
                ]
            ]
        ]
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                print("Create media item failed: \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                return false
            }
            return true
        } catch {
            print("Create media item error: \(error)")
            return false
        }
    }
}
