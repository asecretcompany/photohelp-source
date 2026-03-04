import SwiftUI
import Photos
import GoogleSignIn
import UIKit

/// Detail view for a single shared album with multi-select, share, and copy-to-Google
struct SharedAlbumDetailView: View {
    let album: PHAssetCollection
    
    @State private var assets: [PHAsset] = []
    @State private var selectedIds: Set<String> = []
    @State private var isSelectMode = false
    @StateObject private var backupEngine = GoogleBackupEngine()
    
    private var isGoogleSignedIn: Bool {
        GIDSignIn.sharedInstance.currentUser != nil
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Photo grid
            ScrollView {
                LazyVGrid(columns: [
                    GridItem(.adaptive(minimum: 90), spacing: 4)
                ], spacing: 4) {
                    ForEach(assets, id: \.localIdentifier) { asset in
                        ZStack(alignment: .topTrailing) {
                            AssetThumbnailView(asset: asset)
                                .frame(width: 90, height: 90)
                                .clipped()
                                .cornerRadius(4)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(selectedIds.contains(asset.localIdentifier) ? Color.blue : Color.clear, lineWidth: 3)
                                )
                            
                            if isSelectMode && selectedIds.contains(asset.localIdentifier) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue)
                                    .background(Circle().fill(.white))
                                    .padding(4)
                            }
                        }
                        .onTapGesture {
                            if isSelectMode {
                                toggleSelection(asset)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
            }
            
            // Action bar (visible when items are selected)
            if !selectedIds.isEmpty {
                VStack(spacing: 12) {
                    Text("\(selectedIds.count) photo\(selectedIds.count == 1 ? "" : "s") selected")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    
                    HStack(spacing: 16) {
                        // Share button
                        Button(action: shareSelectedPhotos) {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share")
                            }
                            .font(.body)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .background(Color.blue)
                            .cornerRadius(12)
                        }
                        
                        // Copy to Google (if signed in)
                        if isGoogleSignedIn {
                            Button(action: copyToGoogle) {
                                HStack(spacing: 6) {
                                    Image(systemName: "icloud.and.arrow.up")
                                    Text("To Google")
                                }
                                .font(.body)
                                .fontWeight(.semibold)
                                .foregroundColor(.white)
                                .padding()
                                .frame(maxWidth: .infinity, minHeight: 60)
                                .background(Color.green)
                                .cornerRadius(12)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.vertical, 12)
                .background(Color(.systemBackground))
                .shadow(color: .black.opacity(0.1), radius: 4, y: -2)
            }
        }
        .navigationTitle(album.localizedTitle ?? "Shared Album")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(isSelectMode ? "Done" : "Select") {
                    isSelectMode.toggle()
                    if !isSelectMode {
                        selectedIds.removeAll()
                    }
                }
            }
        }
        .onAppear { loadAssets() }
    }
    
    private func loadAssets() {
        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: album, options: fetchOptions)
        var loaded: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            loaded.append(asset)
        }
        assets = loaded
    }
    
    private func toggleSelection(_ asset: PHAsset) {
        if selectedIds.contains(asset.localIdentifier) {
            selectedIds.remove(asset.localIdentifier)
        } else {
            selectedIds.insert(asset.localIdentifier)
        }
    }
    
    private func shareSelectedPhotos() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        let selected = assets.filter { selectedIds.contains($0.localIdentifier) }
        Task {
            await SharingHelper.shareAssets(selected)
        }
    }
    
    private func copyToGoogle() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        let selected = assets.filter { selectedIds.contains($0.localIdentifier) }
        Task {
            await backupEngine.uploadToGoogle(assets: selected)
        }
    }
}
