import Foundation
import Photos
import GoogleSignIn
import UIKit
import SafariServices

/// Handles bidirectional photo transfers between Apple Photos and Google Photos.
/// Google Photos API strictly prohibits deletion — transfers are always copies.
@MainActor
class GoogleBackupEngine: ObservableObject {
    
    enum BackupState: Equatable {
        case idle
        case uploading(current: Int, total: Int)
        case downloading(current: Int, total: Int)
        case completed(successCount: Int, failCount: Int)
        case pickingPhotos          // User is selecting in the Google Photos picker
        case loadingSelection       // Polling/loading the user's selection
        case error(String)
        
        static func == (lhs: BackupState, rhs: BackupState) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle): return true
            case (.uploading(let a, let b), .uploading(let c, let d)): return a == c && b == d
            case (.downloading(let a, let b), .downloading(let c, let d)): return a == c && b == d
            case (.completed(let a, let b), .completed(let c, let d)): return a == c && b == d
            case (.pickingPhotos, .pickingPhotos): return true
            case (.loadingSelection, .loadingSelection): return true
            case (.error(let a), .error(let b)): return a == b
            default: return false
            }
        }
    }
    
    /// Represents a media item from the Google Photos Picker API
    struct GoogleMediaItem: Identifiable {
        let id: String
        let mimeType: String
        let baseUrl: String
        var thumbnailUrl: String { baseUrl + "=w256-h256" }
        var downloadUrl: String { baseUrl + "=d" }
    }
    
    @Published var state: BackupState = .idle
    @Published var googlePhotos: [GoogleMediaItem] = []
    
    /// Active picker session ID (for cleanup)
    private var activeSessionId: String?
    
    // MARK: - Scopes
    
    // Upload scope (Library API) — still works post-deprecation
    static let photosAppendScope = "https://www.googleapis.com/auth/photoslibrary.appendonly"
    // Download/picker scope (Picker API) — replaces the deprecated photoslibrary.readonly
    static let photosPickerScope = "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"
    
    /// Scopes requested during Google Sign-In (all features)
    static let requiredScopes = [photosAppendScope, photosPickerScope]
    
    // MARK: - Token
    
    /// Gets a valid access token by refreshing if expired. No scope re-verification —
    /// scopes are requested once during initial sign-in (Settings/Welcome).
    private func getAccessToken() async throws -> String {
        guard let user = GIDSignIn.sharedInstance.currentUser else {
            throw NSError(domain: "GoogleBackupEngine", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Not signed in to Google."])
        }
        
        let refreshed = try await user.refreshTokensIfNeeded()
        return refreshed.accessToken.tokenString
    }
    
    // MARK: - Apple → Google (Upload)
    
    /// Upload selected PHAssets to Google Photos via the Library API (appendonly scope).
    func uploadToGoogle(assets: [PHAsset]) async {
        guard GIDSignIn.sharedInstance.currentUser != nil else {
            state = .error("Not signed in to Google. Please sign in first.")
            return
        }
        
        let accessToken: String
        do {
            accessToken = try await getAccessToken()
        } catch {
            state = .error("Could not get Google credentials: \(error.localizedDescription)")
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
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    
    // MARK: - Google → Apple (Picker API Flow)
    
    /// Opens the Google Photos Picker in-app via SFSafariViewController, waits for selection, then loads items.
    func openGooglePhotosPicker() async {
        guard GIDSignIn.sharedInstance.currentUser != nil else {
            state = .error("Not signed in to Google. Please sign in first.")
            return
        }
        
        let accessToken: String
        do {
            accessToken = try await getAccessToken()
        } catch {
            state = .error("Could not get Google credentials: \(error.localizedDescription)")
            return
        }
        
        // 1. Create a picker session
        guard let session = await createPickerSession(accessToken: accessToken) else {
            state = .error("Could not create Google Photos picker session.")
            return
        }
        
        activeSessionId = session.id
        
        // 2. Open the picker in-app using SFSafariViewController
        guard let pickerURL = URL(string: session.pickerUri) else {
            state = .error("Invalid picker URL.")
            return
        }
        
        state = .pickingPhotos
        
        // Present the picker in-app and wait for the user to dismiss it
        let userFinished = await presentPickerInApp(url: pickerURL)
        
        guard userFinished else {
            state = .idle
            await deletePickerSession(id: session.id, accessToken: accessToken)
            activeSessionId = nil
            return
        }
        
        // 3. Poll the session until the selection is confirmed
        state = .loadingSelection
        let completed = await pollPickerSession(id: session.id, accessToken: accessToken)
        
        guard completed else {
            state = .error("Photo selection timed out. Please try again.")
            await deletePickerSession(id: session.id, accessToken: accessToken)
            activeSessionId = nil
            return
        }
        
        // 4. List the selected media items
        let items = await listPickerMediaItems(sessionId: session.id, accessToken: accessToken)
        googlePhotos = items
        
        if items.isEmpty {
            state = .error("No photos were selected.")
        } else {
            state = .idle
        }
        
        // 5. Clean up the session
        await deletePickerSession(id: session.id, accessToken: accessToken)
        activeSessionId = nil
    }
    
    /// Presents the Google Photos picker URL in an in-app SFSafariViewController.
    /// Returns true when the user dismisses the browser (done selecting), false if cancelled.
    private func presentPickerInApp(url: URL) async -> Bool {
        return await withCheckedContinuation { continuation in
            guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let rootVC = windowScene.windows.first?.rootViewController else {
                continuation.resume(returning: false)
                return
            }
            
            // Find the topmost presented view controller
            var topVC = rootVC
            while let presented = topVC.presentedViewController {
                topVC = presented
            }
            
            let coordinator = SafariPickerCoordinator {
                continuation.resume(returning: true)
            }
            // Store coordinator to prevent deallocation
            objc_setAssociatedObject(topVC, &SafariPickerCoordinator.associatedKey, coordinator, .OBJC_ASSOCIATION_RETAIN)
            
            let safariVC = SFSafariViewController(url: url)
            safariVC.delegate = coordinator
            safariVC.modalPresentationStyle = .pageSheet
            safariVC.preferredControlTintColor = .systemBlue
            topVC.present(safariVC, animated: true)
        }
    }
    
    /// Downloads selected Google Photos and saves them to the local Apple photo library.
    func downloadToApple(mediaItems: [GoogleMediaItem]) async {
        guard GIDSignIn.sharedInstance.currentUser != nil else {
            state = .error("Not signed in to Google.")
            return
        }
        
        let accessToken: String
        do {
            accessToken = try await getAccessToken()
        } catch {
            state = .error("Could not get Google credentials: \(error.localizedDescription)")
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
                // Picker API baseUrls need Authorization header
                var request = URLRequest(url: url)
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                request.timeoutInterval = 60
                
                let (data, response) = try await URLSession.shared.data(for: request)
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
                print("Download error: \(error)")
                failCount += 1
            }
        }
        
        state = .completed(successCount: successCount, failCount: failCount)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    
    // MARK: - Picker API Helpers
    
    private struct PickerSession {
        let id: String
        let pickerUri: String
    }
    
    /// Creates a new Picker API session.
    private func createPickerSession(accessToken: String) async -> PickerSession? {
        guard let url = URL(string: "https://photospicker.googleapis.com/v1/sessions") else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = "{}".data(using: .utf8)
        request.timeoutInterval = 30
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            
            guard statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sessionId = json["id"] as? String,
                  let pickerUri = json["pickerUri"] as? String else {
                if let body = String(data: data, encoding: .utf8) {
                    print("📸 Create session failed (status \(statusCode)): \(body)")
                }
                return nil
            }
            
            print("📸 Created picker session: \(sessionId)")
            return PickerSession(id: sessionId, pickerUri: pickerUri)
        } catch {
            print("📸 Create session error: \(error)")
            return nil
        }
    }
    
    /// Polls a picker session until mediaItemsSet becomes true (max ~5 min).
    private func pollPickerSession(id: String, accessToken: String) async -> Bool {
        guard let url = URL(string: "https://photospicker.googleapis.com/v1/sessions/\(id)") else { return false }
        
        let maxAttempts = 60  // 60 attempts × 5s = 5 min timeout
        var interval: TimeInterval = 3
        
        for attempt in 1...maxAttempts {
            do {
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                
                var request = URLRequest(url: url)
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                request.timeoutInterval = 15
                
                let (data, _) = try await URLSession.shared.data(for: request)
                
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let mediaItemsSet = json["mediaItemsSet"] as? Bool, mediaItemsSet {
                        print("📸 User finished picking photos (attempt \(attempt))")
                        return true
                    }
                    
                    // Use recommended polling interval if provided
                    if let pollingConfig = json["pollingConfig"] as? [String: Any],
                       let pollStr = pollingConfig["pollInterval"] as? String {
                        // Format: "5s", "10s", etc.
                        let numStr = pollStr.replacingOccurrences(of: "s", with: "")
                        if let seconds = Double(numStr) {
                            interval = seconds
                        }
                    }
                }
            } catch {
                print("📸 Poll error (attempt \(attempt)): \(error)")
            }
        }
        
        print("📸 Polling timed out after \(maxAttempts) attempts")
        return false
    }
    
    /// Lists the media items the user selected in the picker.
    private func listPickerMediaItems(sessionId: String, accessToken: String) async -> [GoogleMediaItem] {
        var allItems: [GoogleMediaItem] = []
        var pageToken: String? = nil
        
        repeat {
            var urlString = "https://photospicker.googleapis.com/v1/mediaItems?sessionId=\(sessionId)&pageSize=100"
            if let token = pageToken {
                urlString += "&pageToken=\(token)"
            }
            
            guard let url = URL(string: urlString) else { break }
            
            var request = URLRequest(url: url)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 30
            
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
                
                guard statusCode == 200,
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    if let body = String(data: data, encoding: .utf8) {
                        print("📸 List items failed (status \((response as? HTTPURLResponse)?.statusCode ?? -1)): \(body)")
                    }
                    break
                }
                
                if let items = json["mediaItems"] as? [[String: Any]] {
                    let mapped = items.compactMap { item -> GoogleMediaItem? in
                        guard let id = item["id"] as? String,
                              let type = item["type"] as? String else { return nil }
                        
                        // Picker API returns mediaFile with baseUrl
                        if let mediaFile = item["mediaFile"] as? [String: Any],
                           let baseUrl = mediaFile["baseUrl"] as? String,
                           let mimeType = mediaFile["mimeType"] as? String {
                            return GoogleMediaItem(id: id, mimeType: mimeType, baseUrl: baseUrl)
                        }
                        
                        return nil
                    }
                    allItems.append(contentsOf: mapped)
                }
                
                pageToken = json["nextPageToken"] as? String
            } catch {
                print("📸 List items error: \(error)")
                break
            }
        } while pageToken != nil
        
        print("📸 Loaded \(allItems.count) selected photos from Google")
        return allItems
    }
    
    /// Deletes a picker session (cleanup).
    private func deletePickerSession(id: String, accessToken: String) async {
        guard let url = URL(string: "https://photospicker.googleapis.com/v1/sessions/\(id)") else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        
        do {
            let _ = try await URLSession.shared.data(for: request)
            print("📸 Deleted picker session \(id)")
        } catch {
            print("📸 Delete session error: \(error)")
        }
    }
    
    // MARK: - Photo Library Helpers
    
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

// MARK: - Safari Picker Coordinator

/// Delegate for SFSafariViewController used by the Google Photos Picker flow.
/// Calls the completion handler when the user dismisses the in-app browser.
/// SFSafariViewController shares cookies with Safari, so after the first sign-in,
/// subsequent picker opens auto-authenticate — no repeated sign-in needed.
private class SafariPickerCoordinator: NSObject, SFSafariViewControllerDelegate {
    static var associatedKey: UInt8 = 0
    
    let onDismiss: () -> Void
    
    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
    }
    
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        onDismiss()
    }
}
