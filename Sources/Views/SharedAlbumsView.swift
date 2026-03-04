import SwiftUI
import Photos
import UIKit

/// Displays all iOS Shared Albums and lets users browse, select, and share photos
struct SharedAlbumsView: View {
    @State private var sharedAlbums: [PHAssetCollection] = []
    @State private var hasLoaded = false
    
    var body: some View {
        VStack {
            if !hasLoaded {
                ProgressView("Loading Shared Albums...")
                    .onAppear { loadSharedAlbums() }
            } else if sharedAlbums.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "person.2.slash")
                        .font(.system(size: 60))
                        .foregroundColor(.secondary)
                    Text("No Shared Albums Found")
                        .font(.title2)
                    Text("Create a Shared Album in the Photos app to see it here.")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            } else {
                List {
                    ForEach(sharedAlbums, id: \.localIdentifier) { album in
                        NavigationLink(destination: SharedAlbumDetailView(album: album)) {
                            SharedAlbumRow(album: album)
                        }
                    }
                }
            }
        }
        .navigationTitle("Shared Albums")
    }
    
    private func loadSharedAlbums() {
        var albums: [PHAssetCollection] = []
        
        // Fetch iCloud Shared Albums
        let shared = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumCloudShared,
            options: nil
        )
        shared.enumerateObjects { collection, _, _ in
            albums.append(collection)
        }
        
        // Also fetch regular shared albums (My Photo Stream, etc.)
        let myShared = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumMyPhotoStream,
            options: nil
        )
        myShared.enumerateObjects { collection, _, _ in
            albums.append(collection)
        }
        
        sharedAlbums = albums
        hasLoaded = true
    }
}

struct SharedAlbumRow: View {
    let album: PHAssetCollection
    @State private var thumbnailAsset: PHAsset?
    @State private var photoCount: Int = 0
    
    var body: some View {
        HStack(spacing: 16) {
            // Album thumbnail
            if let asset = thumbnailAsset {
                AssetThumbnailView(asset: asset)
                    .frame(width: 60, height: 60)
                    .clipped()
                    .cornerRadius(8)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.gray.opacity(0.2))
                    .frame(width: 60, height: 60)
                    .overlay(
                        Image(systemName: "photo.on.rectangle")
                            .foregroundColor(.secondary)
                    )
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text(album.localizedTitle ?? "Shared Album")
                    .font(.headline)
                
                Text("\(photoCount) photo\(photoCount == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .onAppear { loadAlbumInfo() }
    }
    
    private func loadAlbumInfo() {
        let assets = PHAsset.fetchAssets(in: album, options: nil)
        photoCount = assets.count
        if assets.count > 0 {
            thumbnailAsset = assets.object(at: 0)
        }
    }
}
