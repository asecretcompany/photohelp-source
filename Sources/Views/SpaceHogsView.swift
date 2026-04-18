import SwiftUI
import Photos
import UIKit

struct SpaceHogsView: View {
    @State private var spaceHogs: [SpaceSaverEngine.SizedAsset] = []
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var ignoredCount = 0
    
    // Compression state
    @State private var compressionTarget: SpaceSaverEngine.SizedAsset?
    @State private var compressionPreview: CompressionEngine.CompressionPreview?
    @State private var selectedQuality: CompressionEngine.CompressionQuality = .better
    @State private var isEstimating = false
    @State private var isCompressing = false
    @State private var compressionProgress: Float = 0
    @State private var compressionCurrentIndex = 0
    @State private var compressionTotalCount = 0
    @State private var showCompressionSheet = false
    @State private var compressionResult: CompressionResultInfo?
    
    private let engine = SpaceSaverEngine()
    private let compressionEngine = CompressionEngine()
    
    struct CompressionResultInfo {
        let savedBytes: Int64
        let isError: Bool
        let message: String
    }
    
    var body: some View {
        VStack {
            if isScanning {
                Spacer()
                ProgressView("Finding your biggest videos...")
                    .progressViewStyle(CircularProgressViewStyle())
                    .scaleEffect(1.3)
                Spacer()
            } else if !hasScanned {
                Spacer()
                VStack(spacing: 20) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 60))
                        .foregroundColor(.orange)
                    
                    Text("Find videos that are eating up your storage.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    
                    Button(action: { runScan() }) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text("Find Space Hogs")
                        }
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(Color.orange)
                        .cornerRadius(12)
                    }
                    .padding(.horizontal, 40)
                }
                Spacer()
            } else if spaceHogs.isEmpty {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 60))
                        .foregroundColor(.green)
                    Text("No large videos found!")
                        .font(.title2)
                    Text("Your storage looks great.")
                        .font(.body)
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                // Ignored count indicator
                if ignoredCount > 0 {
                    HStack {
                        Image(systemName: "eye.slash")
                            .foregroundColor(.orange)
                        Text("\(ignoredCount) video\(ignoredCount == 1 ? "" : "s") ignored")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Clear All") {
                            Task {
                                await engine.clearIgnoredSpaceHogs()
                                ignoredCount = 0
                            }
                        }
                        .font(.subheadline)
                        .foregroundColor(.orange)
                    }
                    .padding(.horizontal)
                }
                
                // Space savings summary
                let totalBytes = spaceHogs.reduce(Int64(0)) { $0 + $1.sizeInBytes }
                let estimatedPhotos = totalBytes / 3_000_000
                
                VStack(spacing: 8) {
                    Text("Total: \(formattedSize(totalBytes))")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text("Deleting these videos will save enough space for roughly \(estimatedPhotos) new photos!")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding()
                .background(Color.orange.opacity(0.08))
                .cornerRadius(12)
                .padding(.horizontal)
                
                List {
                    ForEach(Array(spaceHogs.enumerated()), id: \.element.id) { index, hog in
                        SpaceHogRow(sizedAsset: hog, onDelete: {
                            deleteAsset(hog)
                        }, onIgnore: {
                            Task {
                                await engine.ignoreSpaceHog(hog.asset)
                                withAnimation {
                                    spaceHogs.remove(at: index)
                                    ignoredCount += 1
                                }
                            }
                        }, onCompress: {
                            beginCompression(for: hog)
                        })
                        .swipeActions(edge: .leading) {
                            Button {
                                Task {
                                    await engine.ignoreSpaceHog(hog.asset)
                                    withAnimation {
                                        spaceHogs.remove(at: index)
                                    }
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
        .task(id: hasScanned) {
            ignoredCount = await engine.ignoredSpaceHogCount
        }
        .navigationTitle("Space Hogs")
        .sheet(isPresented: $showCompressionSheet) {
            compressionSheet
        }
        .overlay(alignment: .bottom) {
            if let result = compressionResult {
                compressionResultBanner(result)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
    
    private func runScan() {
        isScanning = true
        Task {
            let results = await engine.findTopSpaceHogs(limit: 10)
            await MainActor.run {
                spaceHogs = results
                isScanning = false
                hasScanned = true
                
                // Haptic on scan completion
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            }
        }
    }
    
    private func deleteAsset(_ sizedAsset: SpaceSaverEngine.SizedAsset) {
        // Haptic on destructive action
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        Task {
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: [sizedAsset.asset])
            if success {
                await MainActor.run {
                    spaceHogs.removeAll { $0.id == sizedAsset.id }
                }
            }
        }
    }
    
    // MARK: - Compression Flow
    
    private func beginCompression(for hog: SpaceSaverEngine.SizedAsset) {
        compressionTarget = hog
        isEstimating = true
        showCompressionSheet = true
        
        Task {
            let preview = await compressionEngine.estimateCompression(for: hog.asset)
            await MainActor.run {
                compressionPreview = preview
                isEstimating = false
            }
        }
    }
    
    private func runCompression() {
        guard let target = compressionTarget else { return }
        isCompressing = true
        compressionProgress = 0
        
        Task {
            let result = await compressionEngine.compressVideos(
                [target.asset],
                targetQuality: selectedQuality
            ) { progress, index, total in
                Task { @MainActor in
                    compressionProgress = progress
                    compressionCurrentIndex = index
                    compressionTotalCount = total
                }
            }
            
            await MainActor.run {
                isCompressing = false
                showCompressionSheet = false
                
                switch result {
                case .success(let savedBytes):
                    // Remove from list since original was deleted
                    withAnimation {
                        spaceHogs.removeAll { $0.id == target.id }
                    }
                    compressionResult = CompressionResultInfo(
                        savedBytes: savedBytes,
                        isError: false,
                        message: "Saved \(formattedSize(savedBytes))"
                    )
                case .failure(let error):
                    compressionResult = CompressionResultInfo(
                        savedBytes: 0,
                        isError: true,
                        message: error.localizedDescription
                    )
                }
                
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(compressionResult?.isError == true ? .error : .success)
                
                // Auto-dismiss banner after 3 seconds
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    await MainActor.run {
                        withAnimation { compressionResult = nil }
                    }
                }
            }
        }
    }
    
    // MARK: - Compression Sheet
    
    @ViewBuilder
    private var compressionSheet: some View {
        NavigationView {
            VStack(spacing: 16) {
                if isEstimating {
                    Spacer()
                    ProgressView("Analyzing video...")
                        .progressViewStyle(CircularProgressViewStyle())
                    Spacer()
                } else if isCompressing {
                    Spacer()
                    VStack(spacing: 16) {
                        ProgressView(value: Double(compressionProgress))
                            .progressViewStyle(LinearProgressViewStyle())
                            .padding(.horizontal, 40)
                        
                        Text("Compressing... \(Int(compressionProgress * 100))%")
                            .font(.headline)
                        
                        Text("Do not close the app. This may take a few minutes for large videos.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    Spacer()
                } else if let preview = compressionPreview {
                    compressionPreviewContent(preview)
                } else {
                    Spacer()
                    Text("Could not analyze this video.")
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }
            .navigationTitle("Compress Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showCompressionSheet = false
                    }
                    .disabled(isCompressing)
                }
            }
        }
    }
    
    private func compressionPreviewContent(_ preview: CompressionEngine.CompressionPreview) -> some View {
        VStack(spacing: 16) {
            // Video info
            VStack(spacing: 4) {
                let minutes = Int(preview.duration / 60)
                let seconds = Int(preview.duration.truncatingRemainder(dividingBy: 60))
                Text("\(minutes)m \(seconds)s video • \(preview.originalResolution)")
                    .font(.headline)
                Text("Current size: \(formattedSize(preview.originalBytes))")
                    .font(.body)
                    .foregroundColor(.orange)
            }
            .padding(.top, 8)
            
            Divider()
            
            // Quality picker
            Text("Choose quality")
                .font(.headline)
            
            ForEach(CompressionEngine.CompressionQuality.allCases) { quality in
                let estimatedSize = preview.estimatedBytes(for: quality)
                let savings = preview.savingsBytes(for: quality)
                let savingsPercent = preview.savingsPercent(for: quality)
                
                Button(action: { selectedQuality = quality }) {
                    HStack {
                        Image(systemName: selectedQuality == quality ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selectedQuality == quality ? .indigo : .secondary)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(quality.rawValue)
                                .font(.body)
                                .fontWeight(.medium)
                            Text("~\(formattedSize(estimatedSize)) • Save ~\(savingsPercent)%")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                        
                        if savings > 0 {
                            Text("-\(formattedSize(savings))")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundColor(.green)
                        }
                    }
                    .padding()
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(selectedQuality == quality ? Color.indigo.opacity(0.08) : Color(.systemGray6))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(selectedQuality == quality ? Color.indigo : Color.clear, lineWidth: 2)
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            
            Spacer()
            
            // Warning
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundColor(.blue)
                    .font(.caption)
                Text("The original video goes to Recently Deleted (30 days to recover).")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal)
            
            // Compress button
            Button(action: { runCompression() }) {
                HStack {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                    let savings = preview.savingsBytes(for: selectedQuality)
                    Text("Compress — Save ~\(formattedSize(savings))")
                }
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(.white)
                .padding()
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Color.indigo)
                .cornerRadius(12)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }
    
    // MARK: - Result Banner
    
    private func compressionResultBanner(_ info: CompressionResultInfo) -> some View {
        HStack {
            Image(systemName: info.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(info.isError ? .orange : .green)
            Text(info.message)
                .font(.subheadline)
                .fontWeight(.medium)
        }
        .padding()
        .background(.ultraThinMaterial)
        .cornerRadius(12)
        .padding(.bottom, 80)
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct SpaceHogRow: View {
    let sizedAsset: SpaceSaverEngine.SizedAsset
    let onDelete: () -> Void
    var onIgnore: (() -> Void)? = nil
    var onCompress: (() -> Void)? = nil
    
    var body: some View {
        HStack(spacing: 12) {
            // Video thumbnail
            AssetThumbnailView(asset: sizedAsset.asset)
                .frame(width: 60, height: 60)
                .clipped()
                .cornerRadius(8)
            
            VStack(alignment: .leading, spacing: 4) {
                // Duration
                let minutes = Int(sizedAsset.asset.duration / 60)
                let seconds = Int(sizedAsset.asset.duration.truncatingRemainder(dividingBy: 60))
                Text("\(minutes)m \(seconds)s video")
                    .font(.headline)
                
                // Human-readable size
                Text(formattedSize(sizedAsset.sizeInBytes))
                    .font(.body)
                    .foregroundColor(.orange)
                    .fontWeight(.medium)
            }
            
            Spacer()
            
            // Compress button
            if let onCompress = onCompress {
                Button(action: onCompress) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.body)
                        .foregroundColor(.indigo)
                        .padding(8)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(Color.indigo.opacity(0.1))
                        .cornerRadius(8)
                }
            }
            
            // Ignore button
            if let onIgnore = onIgnore {
                Button(action: onIgnore) {
                    Image(systemName: "eye.slash")
                        .font(.body)
                        .foregroundColor(.orange)
                        .padding(8)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(Color.orange.opacity(0.1))
                        .cornerRadius(8)
                }
            }
            
            // Delete button — icon + label, 60pt target
            Button(role: .destructive, action: onDelete) {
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
        .padding(.vertical, 4)
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
