import SwiftUI
import Photos
import UIKit

struct DuplicateScannerView: View {
    @StateObject private var engine = DuplicateEngine()
    @State private var showDeleteConfirmation = false
    @State private var assetsToDelete: [PHAsset] = []

    private var assetsToDeleteInTrustMode: [PHAsset] {
        engine.exactDuplicates.flatMap { group in
            group.assets.filter { $0.localIdentifier != group.recommendedKeepID }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack {
                if engine.isScanning {
                    VStack(spacing: 8) {
                        ProgressView(value: engine.scanProgress)
                            .progressViewStyle(.linear)
                            .padding(.horizontal)
                        Text(engine.scanProgress < 0.01 ? "Starting scan…" :
                             "Scanning… \(Int(engine.scanProgress * 100))%")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                } else if engine.exactDuplicates.isEmpty && engine.nearMatches.isEmpty {
                    VStack(spacing: 20) {
                        Image(systemName: "photo.badge.checkmark")
                            .font(.system(size: 60))
                            .foregroundColor(.green)
                        Text("Your library looks clean!")
                            .font(.title2)
                    }
                } else {
                    List {
                        if !engine.exactDuplicates.isEmpty {
                            // Trust Mode button — delete all non-recommended assets in one OS prompt
                            if !assetsToDeleteInTrustMode.isEmpty {
                                Section {
                                    Button(action: {
                                        Task {
                                            let generator = UIImpactFeedbackGenerator(style: .medium)
                                            generator.impactOccurred()
                                            let toDelete = assetsToDeleteInTrustMode
                                            let n = toDelete.count
                                            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: toDelete)
                                            if success {
                                                for asset in toDelete {
                                                    engine.removeDeletedAsset(asset)
                                                }
                                                withAnimation {
                                                    engine.trustModeDeletedCount = n
                                                }
                                                Task {
                                                    try? await Task.sleep(for: .seconds(3))
                                                    withAnimation {
                                                        engine.trustModeDeletedCount = nil
                                                    }
                                                }
                                            }
                                        }
                                    }) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "trash")
                                            Text("Delete All Duplicates (Keep Best)")
                                                .font(.headline)
                                        }
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity, minHeight: 60)
                                        .background(Color.red)
                                        .cornerRadius(12)
                                    }
                                    .disabled(engine.isScanning)
                                }
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            }

                            Section(header: Text("Exact Duplicates (\(engine.exactDuplicates.count) groups)")) {
                                ForEach(0..<engine.exactDuplicates.count, id: \.self) { index in
                                    DuplicateGroupRow(group: engine.exactDuplicates[index], onDelete: { asset in
                                        confirmDeletion(of: [asset])
                                    }, onIgnore: {
                                        withAnimation { engine.ignoreExactDuplicateGroup(at: index) }
                                    })
                                    .swipeActions(edge: .leading) {
                                        Button {
                                            withAnimation {
                                                engine.ignoreExactDuplicateGroup(at: index)
                                            }
                                        } label: {
                                            Label("Ignore", systemImage: "eye.slash")
                                        }
                                        .tint(.orange)
                                    }
                                }
                            }
                        }

                        if !engine.nearMatches.isEmpty {
                            Section(header: Text("Near Matches - Burst Photos (\(engine.nearMatches.count) groups)")) {
                                ForEach(0..<engine.nearMatches.count, id: \.self) { index in
                                    DuplicateGroupRow(group: engine.nearMatches[index], onDelete: { asset in
                                        confirmDeletion(of: [asset])
                                    }, onIgnore: {
                                        withAnimation { engine.ignoreNearMatchGroup(at: index) }
                                    })
                                    .swipeActions(edge: .leading) {
                                        Button {
                                            withAnimation {
                                                engine.ignoreNearMatchGroup(at: index)
                                            }
                                        } label: {
                                            Label("Ignore", systemImage: "eye.slash")
                                        }
                                        .tint(.orange)
                                    }
                                }
                            }
                        }
                    }
                }

                // Ignored count indicator
                if engine.ignoredExactCount > 0 || engine.ignoredNearCount > 0 {
                    let total = engine.ignoredExactCount + engine.ignoredNearCount
                    HStack {
                        Image(systemName: "eye.slash")
                            .foregroundColor(.orange)
                        Text("\(total) group\(total == 1 ? "" : "s") ignored")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Clear All") {
                            engine.clearIgnored(for: .exactDuplicates)
                            engine.clearIgnored(for: .nearMatches)
                        }
                        .font(.subheadline)
                        .foregroundColor(.orange)
                    }
                    .padding(.horizontal)
                }

                Spacer()

                HStack(spacing: 16) {
                    Button(action: {
                        Task {
                            await engine.scanForExactDuplicates()
                        }
                    }) {
                        Text("Find Exact Matches")
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity, minHeight: 60) // 60pt minimum hit target
                            .background(engine.isScanning ? Color.gray : Color.blue)
                            .cornerRadius(12)
                    }
                    .disabled(engine.isScanning)

                    Button(action: {
                        Task {
                            await engine.scanForNearMatches()
                        }
                    }) {
                        Text("Find Near Matches")
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity, minHeight: 60) // 60pt minimum hit target
                            .background(engine.isScanning ? Color.gray : Color.purple)
                            .cornerRadius(12)
                    }
                    .disabled(engine.isScanning)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }

            // Trust Mode success banner
            if let n = engine.trustModeDeletedCount {
                VStack {
                    Spacer()
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        Text("\(n) photo\(n == 1 ? "" : "s") moved to Recently Deleted — you have 30 days to change your mind")
                            .font(.subheadline)
                    }
                    .padding()
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
                    .padding(.bottom, 80)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle("Scanner")
    }

    private func confirmDeletion(of assets: [PHAsset]) {
        self.assetsToDelete = assets

        Task {
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()

            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: assets)
            if success {
                // Instantly remove from UI (no slow rescan needed)
                for asset in assets {
                    engine.removeDeletedAsset(asset)
                }
            }
        }
    }
}

struct DuplicateGroupRow: View {
    let group: DuplicateGroup
    let onDelete: (PHAsset) -> Void
    var onIgnore: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(group.assets, id: \.localIdentifier) { asset in
                        let isBest = asset.localIdentifier == group.recommendedKeepID
                        VStack {
                            ZStack(alignment: .bottomLeading) {
                                AssetThumbnailView(asset: asset)
                                    .frame(width: 100, height: 100)
                                    .clipped()
                                    .cornerRadius(8)
                                    .assetPreview(for: asset)

                                // "★ Best" badge (copied from BurstThumbnail pattern)
                                if isBest {
                                    HStack(spacing: 2) {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 8))
                                        Text("Best")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.85))
                                    .cornerRadius(4)
                                    .padding(4)
                                }
                            }

                            // No Mystery Meat: icon + explicit "Delete" label
                            // with 60x60pt minimum hit target
                            Button(role: .destructive, action: {
                                onDelete(asset)
                            }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "trash")
                                    Text("Delete")
                                }
                                .font(.body)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(minWidth: 60, minHeight: 44)
                                .background(Color.red.opacity(0.1))
                                .cornerRadius(8)
                            }
                        }
                    }
                }
            }

            // Group-level ignore button
            if let onIgnore = onIgnore {
                Button(action: onIgnore) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.slash")
                        Text("Ignore Group")
                    }
                    .font(.subheadline)
                    .foregroundColor(.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.1))
                    .cornerRadius(8)
                }
            }
        }
    }
}

struct AssetThumbnailView: View {
    let asset: PHAsset
    @State private var image: UIImage? = nil
    
    var body: some View {
        GeometryReader { geo in
            Group {
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .overlay(ProgressView())
                }
            }
            .onAppear {
                loadImage(size: geo.size)
            }
        }
    }
    
    private func loadImage(size: CGSize) {
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        
        // Convert points to pixels
        let scale = UIScreen.main.scale
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        
        manager.requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFill, options: options) { result, _ in
            if let result = result {
                self.image = result
            }
        }
    }
}
