import SwiftUI
import Photos
import UIKit

enum SpaceHogTab: String, CaseIterable {
    case videos = "Videos"
    case photos = "Photos"
}

struct SpaceHogsView: View {
    @State private var selectedTab: SpaceHogTab = .videos
    
    // Video state
    @State private var spaceHogs: [SpaceSaverEngine.SizedAsset] = []
    @State private var isScanning = false
    @State private var quickPassDone = false
    @State private var hasScanned = false
    @State private var scanProgress: (current: Int, total: Int)?
    @State private var ignoredCount = 0
    @State private var scanTask: Task<Void, Never>?
    
    // Deletion state — prevents interaction while system delete dialog is pending
    @State private var isDeleting = false
    
    // Compression state
    @State private var compressionTarget: SpaceSaverEngine.SizedAsset?
    @State private var compressionPreview: CompressionEngine.CompressionPreview?
    @State private var selectedQuality: CompressionEngine.CompressionQuality = .better
    @State private var isEstimating = false
    @State private var isPreparing = false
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
        VStack(spacing: 0) {
            // Tab picker
            Picker("Mode", selection: $selectedTab) {
                ForEach(SpaceHogTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 4)
            
            if selectedTab == .videos {
                videoContent
            } else {
                PhotoSpaceHogsContent()
            }
        }
        .navigationTitle("Space Hogs")
    }
    
    // MARK: - Video Content
    
    @ViewBuilder
    private var videoContent: some View {
        VStack {
            if isScanning && !quickPassDone {
                Spacer()
                ProgressView("Finding your biggest videos...")
                    .progressViewStyle(CircularProgressViewStyle())
                    .scaleEffect(1.3)
                if let progress = scanProgress {
                    Text("\(progress.current) of \(progress.total) videos scanned")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 8)
                    ProgressView(value: Double(progress.current), total: Double(max(progress.total, 1)))
                        .progressViewStyle(LinearProgressViewStyle())
                        .padding(.horizontal, 40)
                }
                Spacer()
            } else if !hasScanned && !quickPassDone {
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
                    if ignoredCount > 0 {
                        // All results were filtered by ignore — let user clear and rescan
                        Image(systemName: "eye.slash.circle.fill")
                            .font(.system(size: 60))
                            .foregroundColor(.orange)
                        Text("All videos are hidden")
                            .font(.title2)
                        Text("\(ignoredCount) video\(ignoredCount == 1 ? "" : "s") ignored.")
                            .font(.body)
                            .foregroundColor(.secondary)
                        Button(action: {
                            Task {
                                await engine.clearIgnoredSpaceHogs()
                                ignoredCount = 0
                                runScan()
                            }
                        }) {
                            HStack {
                                Image(systemName: "arrow.counterclockwise")
                                Text("Clear & Rescan")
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
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 60))
                            .foregroundColor(.green)
                        Text("No large videos found!")
                            .font(.title2)
                        Text("Your storage looks great.")
                            .font(.body)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
            } else {
                // Background scan progress bar
                if isScanning, let progress = scanProgress {
                    videoScanProgressBar(progress: progress)
                }
                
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
                        SpaceHogRow(sizedAsset: hog, isDisabled: isDeleting, onDelete: {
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
        scanTask?.cancel()
        isScanning = true
        quickPassDone = false
        scanProgress = nil
        
        scanTask = Task {
            let results = await engine.findSpaceHogsProgressively { sorted, scanned, total in
                Task { @MainActor in
                    spaceHogs = sorted
                    scanProgress = (current: scanned, total: total)
                    if scanned >= min(200, total) && !quickPassDone {
                        quickPassDone = true
                        hasScanned = true
                    }
                }
            }
            
            await MainActor.run {
                spaceHogs = results
                isScanning = false
                hasScanned = true
                quickPassDone = true
                ignoredCount = 0 // will be updated by .task
                
                // Haptic on scan completion
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            }
        }
    }
    
    private func videoScanProgressBar(progress: (current: Int, total: Int)) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress.current), total: Double(max(progress.total, 1)))
                .progressViewStyle(LinearProgressViewStyle(tint: .orange))

            Text("\(progress.current)/\(progress.total)")
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()

            Button("Skip") {
                scanTask?.cancel()
                scanTask = nil
                isScanning = false
            }
            .font(.caption)
            .fontWeight(.medium)
            .foregroundColor(.orange)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.05))
    }
    
    private func deleteAsset(_ sizedAsset: SpaceSaverEngine.SizedAsset) {
        guard !isDeleting else { return }
        
        // Haptic on destructive action
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        isDeleting = true
        Task {
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: [sizedAsset.asset])
            await MainActor.run {
                isDeleting = false
                if success {
                    withAnimation {
                        spaceHogs.removeAll { $0.id == sizedAsset.id }
                    }
                }
            }
        }
    }
    
    // MARK: - Compression Flow
    
    private func beginCompression(for hog: SpaceSaverEngine.SizedAsset) {
        guard !isDeleting else { return }
        
        compressionTarget = hog
        compressionPreview = nil  // Reset stale preview from previous attempt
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
        isPreparing = true
        
        Task {
            // Step 1: Export original to temp file (fast, just copies local data)
            guard let tempURL = await compressionEngine.exportOriginal(asset: target.asset) else {
                await MainActor.run {
                    isPreparing = false
                    compressionResult = CompressionResultInfo(
                        savedBytes: 0,
                        isError: true,
                        message: "Could not export the original video."
                    )
                    autoDismissBanner()
                }
                return
            }
            
            await MainActor.run { isPreparing = false }
            
            // Step 2: Show system delete dialog — user sees this BEFORE compression starts
            let deleteApproved = await DeletionEngine.deleteAssetsSafely(assetsToDelete: [target.asset])
            
            if !deleteApproved {
                // User declined — clean up temp file and cancel
                try? FileManager.default.removeItem(at: tempURL)
                await MainActor.run {
                    compressionResult = CompressionResultInfo(
                        savedBytes: 0,
                        isError: false,
                        message: "Compression cancelled."
                    )
                    autoDismissBanner()
                }
                return
            }
            
            // Step 3: User approved — now compress with progress
            await MainActor.run {
                isCompressing = true
                compressionProgress = 0
            }
            
            let result = await compressionEngine.compressFromExportedFile(
                tempURL,
                originalAsset: target.asset,
                targetQuality: selectedQuality
            ) { progress in
                Task { @MainActor in
                    compressionProgress = progress
                }
            }
            
            // Clean up temp file
            try? FileManager.default.removeItem(at: tempURL)
            
            await MainActor.run {
                isCompressing = false
                showCompressionSheet = false
                
                switch result {
                case .success(let savedBytes):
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
                autoDismissBanner()
            }
        }
    }
    
    private func autoDismissBanner() {
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await MainActor.run {
                withAnimation { compressionResult = nil }
            }
        }
    }
    
    // MARK: - Compression Sheet
    
    @ViewBuilder
    private var compressionSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if isEstimating {
                    Spacer()
                    ProgressView("Analyzing video...")
                        .progressViewStyle(CircularProgressViewStyle())
                    Spacer()
                } else if isPreparing {
                    Spacer()
                    ProgressView("Preparing...")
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
                    .disabled(isCompressing || isPreparing)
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
            
            // Info
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundColor(.blue)
                    .font(.caption)
                Text("You’ll be asked to confirm deleting the original. It moves to Recently Deleted for 30 days.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal)
            
            // Compress button
            Button(action: { runCompression() }) {
                HStack {
                    Image(systemName: "rectangle.compress.vertical")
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
    var isDisabled: Bool = false
    let onDelete: () -> Void
    var onIgnore: (() -> Void)? = nil
    var onCompress: (() -> Void)? = nil
    
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                // Video thumbnail
                AssetThumbnailView(asset: sizedAsset.asset)
                    .frame(width: 60, height: 60)
                    .clipped()
                    .cornerRadius(8)
                    .assetPreview(for: sizedAsset.asset)
                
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
            }
            
            // Action buttons on a separate row
            HStack(spacing: 10) {
                // Compress button
                if let onCompress = onCompress {
                    Button(action: onCompress) {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.compress.vertical")
                            Text("Compress")
                        }
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(.indigo)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 36)
                        .background(Color.indigo.opacity(0.1))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.borderless)
                }
                
                // Ignore button
                if let onIgnore = onIgnore {
                    Button(action: onIgnore) {
                        HStack(spacing: 4) {
                            Image(systemName: "eye.slash")
                            Text("Ignore")
                        }
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(.orange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 36)
                        .background(Color.orange.opacity(0.1))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.borderless)
                }
                
                Spacer()
                
                // Delete button
                Button(role: .destructive, action: onDelete) {
                    HStack(spacing: 4) {
                        Image(systemName: "trash")
                        Text("Delete")
                    }
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 36)
                    .background(Color.red.opacity(0.1))
                    .cornerRadius(8)
                }
                .buttonStyle(.borderless)
            }
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.5 : 1.0)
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
